#!/usr/bin/env bash
# ==============================================================================
# local-ops 环境预检库
# 检查运行时依赖是否满足
# 用法: source 此文件后调用 require_* 函数
# ==============================================================================

# 检查命令是否存在
require_cmd() {
    local cmd="$1" hint="${2:-}"
    if ! command -v "$cmd" &>/dev/null; then
        log_error "需要命令: $cmd"
        [[ -n "$hint" ]] && log_info "提示: $hint"
        return 1
    fi
}

# 检查文件是否存在
require_file() {
    local path="$1" desc="${2:-文件}"
    if [[ ! -f "$path" ]]; then
        log_error "$desc 不存在: $path"
        return 1
    fi
}

# 检查目录是否存在
require_dir() {
    local path="$1" desc="${2:-目录}"
    if [[ ! -d "$path" ]]; then
        log_error "$desc 不存在: $path"
        return 1
    fi
}

# 检查 inventory 文件
require_inventory() {
    require_file "$INVENTORY" "配置清单 (inventory)"
}

# 检查 root 权限
require_root() {
    if [[ $EUID -ne 0 ]]; then
        log_error "此操作需要 root 权限，请用 sudo 运行"
        return 1
    fi
}

# 检查 Python 3 和 yaml 模块
require_python_yaml() {
    require_cmd "python3" "安装: sudo pacman -S python"
    python3 -c "import yaml" 2>/dev/null || {
        log_error "Python yaml 模块未安装"
        log_info "安装: sudo pacman -S python-yaml"
        return 1
    }
}

# 检查 Docker
require_docker() {
    require_cmd "docker" "安装: sudo pacman -S docker"
    if ! docker info &>/dev/null; then
        log_error "Docker 守护进程未运行"
        log_info "启动: sudo systemctl start docker"
        return 1
    fi
}
