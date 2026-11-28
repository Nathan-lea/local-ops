#!/usr/bin/env bash
# ==============================================================================
# AUR 静态分析器测试骨架
# ==============================================================================
# 用法: bash tests/test-aur-audit.sh [filter]...
#   无参数运行全部测试；给定参数时运行名称包含任一 filter 的测试。
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
ANALYZER="$PROJECT_ROOT/scripts/security/lib/aur-analyze.py"
AUDIT="$PROJECT_ROOT/scripts/security/aur-audit.sh"
FIXTURES="$PROJECT_ROOT/tests/fixtures/aur"
CANARY="/tmp/opencode/aur-audit-must-not-exist"
TRUSTED="github.com,gitlab.com,aur.archlinux.org,codeberg.org"
TMP_ROOT="$(mktemp -d /tmp/opencode/aur-audit-cli.XXXXXX)"
trap 'rm -rf -- "$TMP_ROOT"' EXIT

# 隔离缓存与报告目录，避免污染真实 ~/.cache 与 reports/
audit_env() {
    AUR_AUDIT_FIXTURE_DIR="$FIXTURES" \
    AUR_AUDIT_CACHE_DIR="$TMP_ROOT/cache" \
    AUR_AUDIT_REPORT_DIR="$TMP_ROOT/reports" \
    bash "$AUDIT" "$@"
}

PASS_COUNT=0
FAIL_COUNT=0
ASSERT_FAILED=false

# --- 断言工具 -----------------------------------------------------------------

assert_eq() {
    local expected="${1:-}" actual="${2:-}" msg="${3:-assert_eq}"
    if [[ "$expected" == "$actual" ]]; then
        printf '    [OK] %s\n' "$msg"
    else
        ASSERT_FAILED=true
        printf '    [FAIL] %s (expected=%q, actual=%q)\n' "$msg" "$expected" "$actual" >&2
        return 1
    fi
}

assert_contains() {
    local haystack="${1:-}" needle="${2:-}" msg="${3:-assert_contains}"
    if [[ "$haystack" == *"$needle"* ]]; then
        printf '    [OK] %s\n' "$msg"
    else
        ASSERT_FAILED=true
        printf '    [FAIL] %s (missing=%q)\n' "$msg" "$needle" >&2
        return 1
    fi
}

run_test() {
    local name="$1" test_fn="$2"
    ASSERT_FAILED=false
    printf '\n>>> %s\n' "$name"
    "$test_fn" || true
    if [[ "$ASSERT_FAILED" == "true" ]]; then
        printf '[FAIL] %s\n' "$name" >&2
        FAIL_COUNT=$((FAIL_COUNT + 1))
    else
        printf '[PASS] %s\n' "$name"
        PASS_COUNT=$((PASS_COUNT + 1))
    fi
}

json_field() {
    printf '%s' "$1" | jq -r "$2" 2>/dev/null || true
}

# --- 测试用例 -----------------------------------------------------------------

test_check_fixture_safe_and_risky() {
    local out rc=0 json rc_json=0 report

    out=$(audit_env check demo-safe) || rc=$?
    assert_eq 0 "$rc" "check demo-safe exit code"
    assert_contains "$out" "ALLOW" "safe verdict ALLOW"

    json=$(audit_env check demo-risky --json) || rc_json=$?
    assert_eq 0 "$rc_json" "check demo-risky --json exit code"
    assert_eq "true" "$(json_field "$json" '.verdict == "BLOCK"')" "risky verdict BLOCK"
    assert_contains "$json" "P1" "risky JSON includes P1"

    report=$(find "$TMP_ROOT/reports" -type f -name '*_demo-safe.json' -print -quit 2>/dev/null || true)
    if [[ -n "$report" ]] && jq -e . "$report" >/dev/null 2>&1; then
        printf '    [OK] safe report generated and valid JSON\n'
    else
        ASSERT_FAILED=true
        printf '    [FAIL] safe report missing or invalid JSON\n' >&2
    fi

    report=$(find "$TMP_ROOT/reports" -type f -name '*_demo-risky.json' -print -quit 2>/dev/null || true)
    if [[ -n "$report" ]] && jq -e . "$report" >/dev/null 2>&1; then
        printf '    [OK] risky report generated and valid JSON\n'
    else
        ASSERT_FAILED=true
        printf '    [FAIL] risky report missing or invalid JSON\n' >&2
    fi
}

test_check_rejects_bad_pkgname() {
    rm -f "$CANARY"
    local out rc=0
    out=$(audit_env check 'x; rm -rf /' 2>&1) || rc=$?
    if (( rc != 0 )); then
        printf '    [OK] invalid package name rejected (rc=%s)\n' "$rc"
    else
        ASSERT_FAILED=true
        printf '    [FAIL] invalid package name was not rejected\n' >&2
    fi
    assert_contains "$out" "invalid package name" "invalid package name error message"
    if [[ -e "$CANARY" ]]; then
        ASSERT_FAILED=true
        printf '    [FAIL] injected command was executed: %s\n' "$CANARY" >&2
    else
        printf '    [OK] injected command was not executed\n'
    fi
}

test_scan_installed_list() {
    local bin="$TMP_ROOT/bin" rc=0 rc_json=0 out json
    mkdir -p "$bin"
    cat > "$bin/pacman" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
    -Qm|-Q) printf 'demo-safe 1.2.3-1\n' ;;
    *) exit 1 ;;
esac
EOF
    chmod +x "$bin/pacman"

    out=$(PATH="${bin}:${PATH}" \
        AUR_AUDIT_FIXTURE_DIR="$FIXTURES" \
        AUR_AUDIT_CACHE_DIR="$TMP_ROOT/cache-scan" \
        AUR_AUDIT_REPORT_DIR="$TMP_ROOT/reports-scan" \
        bash "$AUDIT" scan) || rc=$?
    assert_eq 0 "$rc" "scan exit code"
    assert_contains "$out" "demo-safe" "scan table includes demo-safe"

    json=$(PATH="${bin}:${PATH}" \
        AUR_AUDIT_FIXTURE_DIR="$FIXTURES" \
        AUR_AUDIT_CACHE_DIR="$TMP_ROOT/cache-scan" \
        AUR_AUDIT_REPORT_DIR="$TMP_ROOT/reports-scan" \
        bash "$AUDIT" scan --json) || rc_json=$?
    assert_eq 0 "$rc_json" "scan --json exit code"
    assert_eq "true" "$(json_field "$json" 'length == 1 and .[0].package == "demo-safe"')" \
        "scan --json is an array with demo-safe"
}

test_unknown_source_blocks() {
    local out rc=0
    out=$(AUR_AUDIT_FIXTURE_DIR="$FIXTURES" \
        AUR_AUDIT_CACHE_DIR="$TMP_ROOT/cache-nosrc" \
        AUR_AUDIT_REPORT_DIR="$TMP_ROOT/reports-nosrc" \
        bash "$AUDIT" check demo-nosrc --json) || rc=$?
    assert_eq 0 "$rc" "check demo-nosrc exit code"
    assert_contains "$out" "UNKNOWN_SOURCE" "UNKNOWN_SOURCE finding present"
    assert_eq "unavailable" "$(json_field "$out" '.source_status')" "source_status unavailable"
    # spec 第 90 行：JSON verdict 保持 REVIEW；闸门（Task 3）负责按 BLOCK 处理。
    assert_eq "REVIEW" "$(json_field "$out" '.verdict')" "verdict stays REVIEW per spec line 90"
}

test_verify_version_contract() {
    local out rc=0 out2 rc2=0 out3 rc3=0
    out=$(audit_env verify demo-safe 1.2.3-1) || rc=$?
    assert_eq 0 "$rc" "verify unchanged exit 0"
    assert_eq "1.2.3-1" "$out" "verify prints current version"

    out2=$(audit_env verify demo-safe 0.0.1) || rc2=$?
    assert_eq 1 "$rc2" "verify changed exit 1"
    assert_eq "1.2.3-1" "$out2" "verify still prints current version"

    out3=$(audit_env verify 'x; rm -rf /' 1 2>/dev/null) || rc3=$?
    if (( rc3 != 0 )); then
        printf '    [OK] verify rejects invalid name (rc=%s)\n' "$rc3"
    else
        ASSERT_FAILED=true
        printf '    [FAIL] verify accepted invalid name\n' >&2
    fi
}

test_disabled_config_exit4() {
    local cfg="$TMP_ROOT/disabled.yaml" err="$TMP_ROOT/disabled.stderr" out rc=0
    local scan_err="$TMP_ROOT/disabled-scan.stderr" scan_out scan_rc=0
    cat > "$cfg" <<'EOF'
security:
  aur_audit:
    enabled: false
EOF

    out=$(AUR_AUDIT_CONFIG="$cfg" \
        AUR_AUDIT_CACHE_DIR="$TMP_ROOT/cache-disabled" \
        AUR_AUDIT_REPORT_DIR="$TMP_ROOT/reports-disabled" \
        AUR_AUDIT_FIXTURE_DIR="$FIXTURES" \
        bash "$AUDIT" check demo-safe --json 2>"$err") || rc=$?
    assert_eq 4 "$rc" "disabled check exit code"
    assert_eq "" "$out" "disabled check emits no stdout"
    assert_contains "$(cat "$err")" "disabled" "disabled check warns on stderr"
    if [[ "$out" == *verdict* ]]; then
        ASSERT_FAILED=true
        printf '    [FAIL] disabled check emitted a verdict in stdout\n' >&2
    else
        printf '    [OK] disabled check emitted no verdict field\n'
    fi

    scan_out=$(AUR_AUDIT_CONFIG="$cfg" \
        AUR_AUDIT_CACHE_DIR="$TMP_ROOT/cache-disabled" \
        AUR_AUDIT_REPORT_DIR="$TMP_ROOT/reports-disabled" \
        AUR_AUDIT_FIXTURE_DIR="$FIXTURES" \
        bash "$AUDIT" scan --json 2>"$scan_err") || scan_rc=$?
    assert_eq 4 "$scan_rc" "disabled scan exit code"
    assert_eq "" "$scan_out" "disabled scan emits no stdout"
    assert_contains "$(cat "$scan_err")" "disabled" "disabled scan warns on stderr"
    if [[ "$scan_out" == *verdict* ]]; then
        ASSERT_FAILED=true
        printf '    [FAIL] disabled scan emitted a verdict in stdout\n' >&2
    else
        printf '    [OK] disabled scan emitted no verdict field\n'
    fi
}

test_analyzer_safe_fixture() {
    local meta='{"NumVotes":5,"Popularity":5.0,"OutOfDate":null,"Maintainer":"alice"}'
    local out rc=0
    # 故意传入不存在的 .SRCINFO：可选参数必须被容忍
    out=$(python3 "$ANALYZER" \
        --pkgbuild "$FIXTURES/safe/PKGBUILD" \
        --srcinfo "$FIXTURES/safe/.SRCINFO" \
        --meta "$meta" \
        --trusted-domains "$TRUSTED" \
        --block-score 60) || rc=$?
    assert_eq 0 "$rc" "analyzer exit code"
    assert_eq "demo-safe" "$(json_field "$out" '.package')" "package"
    assert_eq "ALLOW" "$(json_field "$out" '.verdict')" "verdict"
    assert_eq "true" "$(json_field "$out" '.score < 30')" "score < 30"
    assert_eq "available" "$(json_field "$out" '.metadata_status')" "metadata_status"
    assert_eq "available" "$(json_field "$out" '.source_status')" "source_status"
}

test_analyzer_risky_fixture() {
    local meta='{"NumVotes":5,"Popularity":5.0,"OutOfDate":null,"Maintainer":"alice"}'
    local out rc=0
    # 故意省略 --srcinfo：该参数是可选的
    out=$(python3 "$ANALYZER" \
        --pkgbuild "$FIXTURES/risky/PKGBUILD" \
        --meta "$meta" \
        --trusted-domains "$TRUSTED" \
        --block-score 60) || rc=$?
    assert_eq 0 "$rc" "analyzer exit code"
    assert_eq "BLOCK" "$(json_field "$out" '.verdict')" "verdict"
    assert_eq "true" "$(json_field "$out" '.score >= 60')" "score >= 60"

    local ids
    ids=$(json_field "$out" '.findings[].id')
    local id
    for id in P1 P2 P3 P4 P6 P7; do
        assert_contains "$ids" "$id" "findings include $id"
    done
    assert_eq "0" "$(json_field "$out" '[.findings[] | select((.evidence // "") == "" or (.evidence | length) > 120)] | length')" "findings have evidence <= 120 chars"
}

test_analyzer_never_executes_pkgbuild() {
    rm -f "$CANARY"
    # 先断言 fixture 中存在该 shell 命令文本，再确认分析器没有真正执行它
    assert_contains "$(cat "$FIXTURES/risky/PKGBUILD")" \
        "touch /tmp/opencode/aur-audit-must-not-exist" "risky fixture contains canary command"

    local out rc=0
    out=$(python3 "$ANALYZER" \
        --pkgbuild "$FIXTURES/risky/PKGBUILD" \
        --meta '{"NumVotes":5,"Popularity":5.0,"OutOfDate":null,"Maintainer":"alice"}' \
        --trusted-domains "$TRUSTED" \
        --block-score 60) || rc=$?
    assert_eq 0 "$rc" "analyzer exit code"
    assert_eq "BLOCK" "$(json_field "$out" '.verdict')" "verdict"
    if [[ -e "$CANARY" ]]; then
        ASSERT_FAILED=true
        printf '    [FAIL] canary was created: %s\n' "$CANARY" >&2
    else
        printf '    [OK] canary was not created\n'
    fi
}

test_analyzer_unknown_source() {
    local missing="/tmp/opencode/aur-audit-no-such-PKGBUILD"
    rm -f "$missing"
    local meta='{"NumVotes":5,"Popularity":5.0,"OutOfDate":null,"Maintainer":"alice"}'
    local out rc=0
    out=$(python3 "$ANALYZER" \
        --pkgbuild "$missing" \
        --meta "$meta" \
        --trusted-domains "$TRUSTED" \
        --block-score 60) || rc=$?
    assert_eq 0 "$rc" "analyzer exit code"
    assert_eq "REVIEW" "$(json_field "$out" '.verdict')" "unauditable source is REVIEW"
    assert_eq "unavailable" "$(json_field "$out" '.source_status')" "source_status"
    assert_eq "available" "$(json_field "$out" '.metadata_status')" "metadata_status"
    assert_contains "$(json_field "$out" '.findings[].id')" "UNKNOWN_SOURCE" "UNKNOWN_SOURCE finding"

    local out_both rc_both=0
    out_both=$(python3 "$ANALYZER" --pkgbuild "$missing") || rc_both=$?
    assert_eq 0 "$rc_both" "analyzer exit code (no metadata)"
    assert_eq "BLOCK" "$(json_field "$out_both" '.verdict')" "both sources unavailable is BLOCK"
}

test_analyzer_metadata_evidence_raw() {
    local meta='{"NumVotes":1,"Popularity":0.01,"OutOfDate":123456789,"Maintainer":"alice","LastModified":1}'
    local out rc=0
    out=$(python3 "$ANALYZER" \
        --pkgbuild "$FIXTURES/safe/PKGBUILD" \
        --meta "$meta" \
        --trusted-domains "$TRUSTED" \
        --block-score 60) || rc=$?
    assert_eq 0 "$rc" "analyzer exit code"

    local ids
    ids=$(json_field "$out" '.findings[].id')
    local id ev
    for id in M1 M3 M4; do
        assert_contains "$ids" "$id" "finding $id present"
        ev=$(json_field "$out" ".findings[] | select(.id == \"$id\") | .evidence")
        assert_contains "$meta" "$ev" "$id evidence is a raw substring of --meta"
    done
}

test_analyzer_skip_comment_still_p7() {
    local tmpdir
    tmpdir=$(mktemp -d /tmp/opencode/aur-audit-skip.XXXXXX)
    cat > "$tmpdir/PKGBUILD" <<'EOF'
pkgname=demo-skip
pkgver=1.0.0
pkgrel=1
source=('https://evil.example/x.tar.gz')
sha256sums=('SKIP') # skipped
EOF
    local out rc=0
    out=$(python3 "$ANALYZER" \
        --pkgbuild "$tmpdir/PKGBUILD" \
        --meta '{"NumVotes":5,"Popularity":5.0,"OutOfDate":null,"Maintainer":"alice"}' \
        --trusted-domains "$TRUSTED" \
        --block-score 60) || rc=$?
    rm -rf "$tmpdir"
    assert_eq 0 "$rc" "analyzer exit code"
    assert_contains "$(json_field "$out" '.findings[].id')" "P7" "SKIP with trailing comment still triggers P7"
}

test_analyzer_multiline_skip_still_p7() {
    local tmpdir
    tmpdir=$(mktemp -d /tmp/opencode/aur-audit-multiline-skip.XXXXXX)
    cat > "$tmpdir/PKGBUILD" <<'EOF'
pkgname=demo-multiline-skip
pkgver=1.0.0
pkgrel=1
source=('https://evil.example/x.tar.gz')
sha256sums=(
  'SKIP'
)
EOF
    cat > "$tmpdir/PKGBUILD.git" <<'EOF'
pkgname=demo-multiline-git
pkgver=1.0.0
pkgrel=1
source=('git+https://github.com/x/demo.git?rev=abc123')
sha256sums=(
  'SKIP'
)
EOF
    local meta='{"NumVotes":5,"Popularity":5.0,"OutOfDate":null,"Maintainer":"alice"}'
    local out out_vcs rc=0 rc_vcs=0
    out=$(python3 "$ANALYZER" \
        --pkgbuild "$tmpdir/PKGBUILD" \
        --meta "$meta" \
        --trusted-domains "$TRUSTED" \
        --block-score 60) || rc=$?
    assert_eq 0 "$rc" "analyzer exit code"
    assert_contains "$(json_field "$out" '.findings[].id')" "P7" "multi-line SKIP still triggers P7 for non-VCS"

    out_vcs=$(python3 "$ANALYZER" \
        --pkgbuild "$tmpdir/PKGBUILD.git" \
        --meta "$meta" \
        --trusted-domains "$TRUSTED" \
        --block-score 60) || rc_vcs=$?
    rm -rf "$tmpdir"
    assert_eq 0 "$rc_vcs" "analyzer exit code (VCS)"
    assert_eq "false" "$(json_field "$out_vcs" 'any(.findings[]; .id == "P7")')" "multi-line SKIP exempt for VCS"
}

# --- 运行 ---------------------------------------------------------------------

filters=("$@")
should_run() {
    local name="$1" f
    (( ${#filters[@]} == 0 )) && return 0
    for f in "${filters[@]}"; do
        [[ "$name" == *"$f"* ]] && return 0
    done
    return 1
}

printf '========================================\n'
printf ' AUR 静态分析器测试\n'
printf '========================================\n'

if should_run test_check_fixture_safe_and_risky; then
    run_test test_check_fixture_safe_and_risky test_check_fixture_safe_and_risky
fi

if should_run test_check_rejects_bad_pkgname; then
    run_test test_check_rejects_bad_pkgname test_check_rejects_bad_pkgname
fi

if should_run test_scan_installed_list; then
    run_test test_scan_installed_list test_scan_installed_list
fi

if should_run test_unknown_source_blocks; then
    run_test test_unknown_source_blocks test_unknown_source_blocks
fi

if should_run test_verify_version_contract; then
    run_test test_verify_version_contract test_verify_version_contract
fi

if should_run test_disabled_config_exit4; then
    run_test test_disabled_config_exit4 test_disabled_config_exit4
fi

if should_run test_analyzer_safe_fixture; then
    run_test test_analyzer_safe_fixture test_analyzer_safe_fixture
fi

if should_run test_analyzer_risky_fixture; then
    run_test test_analyzer_risky_fixture test_analyzer_risky_fixture
fi

if should_run test_analyzer_never_executes_pkgbuild; then
    run_test test_analyzer_never_executes_pkgbuild test_analyzer_never_executes_pkgbuild
fi

if should_run test_analyzer_unknown_source; then
    run_test test_analyzer_unknown_source test_analyzer_unknown_source
fi

if should_run test_analyzer_metadata_evidence_raw; then
    run_test test_analyzer_metadata_evidence_raw test_analyzer_metadata_evidence_raw
fi

if should_run test_analyzer_skip_comment_still_p7; then
    run_test test_analyzer_skip_comment_still_p7 test_analyzer_skip_comment_still_p7
fi

if should_run test_analyzer_multiline_skip_still_p7; then
    run_test test_analyzer_multiline_skip_still_p7 test_analyzer_multiline_skip_still_p7
fi

printf '\n----------------------------------------\n'
printf '结果: %d PASS, %d FAIL\n' "$PASS_COUNT" "$FAIL_COUNT"
(( FAIL_COUNT == 0 ))
