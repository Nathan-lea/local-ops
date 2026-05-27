#!/bin/bash
# ==============================================================================
# local-ops 测试运行器
# ==============================================================================
# 运行所有测试并输出摘要
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

source "$PROJECT_ROOT/scripts/lib/lib-util.sh"
init_logging "$@"

echo "========================================"
echo " local-ops 测试套件"
echo " $(date '+%Y-%m-%d %H:%M:%S')"
echo "========================================"
echo ""

# --- Bats 测试 ---
if command -v bats &>/dev/null; then
    echo ">>> 运行 Bats 测试..."
    bats "$SCRIPT_DIR/bats/" 2>&1 || true
else
    echo "[WARN] bats 未安装, 跳过 Bats 测试"
    echo "  安装: sudo pacman -S bats bats-support bats-assert"
fi

echo ""
echo "========================================"
echo " 测试完成"
echo "========================================"
