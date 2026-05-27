#!/usr/bin/env bats
# ==============================================================================
# local-ops 冒烟测试
# ==============================================================================
# 检查所有脚本文件是否存在、可执行、无语法错误
# ==============================================================================

setup() {
    load '/usr/lib/bats-support/load.bash'
    load '/usr/lib/bats-assert/load.bash'
    PROJECT_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
}

# --- 核心脚本存在性 ---

@test "核心脚本: pkg.sh 存在" {
    [[ -f "$PROJECT_ROOT/scripts/core/pkg.sh" ]]
}

@test "核心脚本: docker.sh 存在" {
    [[ -f "$PROJECT_ROOT/scripts/core/docker.sh" ]]
}

@test "核心脚本: health.sh 存在" {
    [[ -f "$PROJECT_ROOT/scripts/core/health.sh" ]]
}

@test "核心脚本: security.sh 存在" {
    [[ -f "$PROJECT_ROOT/scripts/core/security.sh" ]]
}

# --- 入口脚本存在性 ---

@test "入口: pkg.sh 存在" {
    [[ -f "$PROJECT_ROOT/scripts/pkg.sh" ]]
}

@test "入口: docker-apps.sh 存在" {
    [[ -f "$PROJECT_ROOT/scripts/docker-apps.sh" ]]
}

@test "入口: health-check.sh 存在" {
    [[ -f "$PROJECT_ROOT/scripts/health-check.sh" ]]
}

@test "入口: security-scan.sh 存在" {
    [[ -f "$PROJECT_ROOT/scripts/security-scan.sh" ]]
}

@test "入口: setup.sh 存在" {
    [[ -f "$PROJECT_ROOT/scripts/setup.sh" ]]
}

# --- 子模块存在性 ---

@test "健康检查子模块存在" {
    for f in check-cpu check-disk check-mem check-docker; do
        [[ -f "$PROJECT_ROOT/scripts/health/${f}.sh" ]]
    done
}

@test "安全扫描子模块存在" {
    for f in scan-firewall scan-docker scan-audit; do
        [[ -f "$PROJECT_ROOT/scripts/security/${f}.sh" ]]
    done
}

@test "存储子模块存在" {
    for f in disk backup cleanup; do
        [[ -f "$PROJECT_ROOT/scripts/storage/${f}.sh" ]]
    done
}

@test "网络子模块存在" {
    [[ -f "$PROJECT_ROOT/scripts/network/net.sh" ]]
}

@test "系统子模块存在" {
    for f in kernel services users; do
        [[ -f "$PROJECT_ROOT/scripts/system/${f}.sh" ]]
    done
}

@test "监控子模块存在" {
    for f in perf alert; do
        [[ -f "$PROJECT_ROOT/scripts/monitor/${f}.sh" ]]
    done
}

# --- 脚本可执行 ---

@test "所有脚本文件可执行" {
    local perms
    perms=$(find "$PROJECT_ROOT/scripts" -name '*.sh' ! -executable | wc -l)
    [[ "$perms" -eq 0 ]]
}

# --- ShellCheck 语法检查 ---

@test "ShellCheck: 核心脚本" {
    if command -v shellcheck &>/dev/null; then
        for f in "$PROJECT_ROOT/scripts/core/"*.sh; do
            shellcheck -x -s bash "$f"
        done
    else
        skip "shellcheck 未安装"
    fi
}

@test "ShellCheck: 健康模块" {
    if command -v shellcheck &>/dev/null; then
        for f in "$PROJECT_ROOT/scripts/health/"*.sh; do
            shellcheck -x -s bash "$f"
        done
    else
        skip "shellcheck 未安装"
    fi
}

@test "ShellCheck: 安全模块" {
    if command -v shellcheck &>/dev/null; then
        for f in "$PROJECT_ROOT/scripts/security/"*.sh; do
            shellcheck -x -s bash "$f"
        done
    else
        skip "shellcheck 未安装"
    fi
}

# --- 共享库 ---

@test "共享库: lib-yaml.sh 存在" {
    [[ -f "$PROJECT_ROOT/scripts/lib/lib-yaml.sh" ]]
}

@test "共享库: lib-util.sh 存在" {
    [[ -f "$PROJECT_ROOT/scripts/lib/lib-util.sh" ]]
}

@test "共享库: lib-env.sh 存在" {
    [[ -f "$PROJECT_ROOT/scripts/lib/lib-env.sh" ]]
}

# --- 配置文件 ---

@test "配置: inventory/local.yaml 存在" {
    [[ -f "$PROJECT_ROOT/inventory/local.yaml" ]]
}

@test "配置: 文档模板存在" {
    [[ -f "$PROJECT_ROOT/docs/TEMPLATE.md" ]]
}

@test "配置: 日志模板存在" {
    [[ -f "$PROJECT_ROOT/ops-log/TEMPLATE.md" ]]
}

# --- systemd 单元 ---

@test "systemd 定时器单元存在" {
    for s in health security cleanup backup; do
        [[ -f "$PROJECT_ROOT/systemd/local-ops-${s}.service" ]]
        [[ -f "$PROJECT_ROOT/systemd/local-ops-${s}.timer" ]]
    done
}
