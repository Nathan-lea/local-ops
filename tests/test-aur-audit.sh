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
FIXTURES="$PROJECT_ROOT/tests/fixtures/aur"
CANARY="/tmp/opencode/aur-audit-must-not-exist"
TRUSTED="github.com,gitlab.com,aur.archlinux.org,codeberg.org"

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
