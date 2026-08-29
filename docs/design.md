# local-ops 设计文档

> **最后更新**: 2026-05-19

## 1. 项目定位

本地工作站（Arch Linux / EndeavourOS）的自动化运维工具，覆盖：
- 软件包声明式管理（安装/更新/删除）
- Docker 应用统一管理
- 系统健康巡检
- 安全扫描

## 2. 核心设计

### 声明式 Inventory

`inventory/local.yaml` 是唯一真相源，描述系统应该处于的状态。脚本负责将实际状态同步到声明状态。

### YAML 解析策略

- 优先使用 `yq`（快速，原生支持）
- 不可用时回退到 `python3`（Arch 默认安装）
- 通过 `scripts/lib-yaml.sh` 统一封装，所有脚本共享

### 包管理设计

- `bootstrap` 从当前系统生成初始列表 → 用户审阅
- `sync` 安装声明中有但系统没有的包
- `--prune` 删除系统有但声明中没有的包（需交互确认）
- AUR 包通过 yay 管理

### Docker 应用设计

- 每个应用一个 `docker/<name>/compose.yaml`
- inventory 中声明 enabled/disabled 状态
- `migrate` 子命令可将现有容器迁移到 compose 管理

### 监控设计

- systemd user timer 定时运行检查脚本
- 健康检查每小时，安全扫描每天
- 结果写入 journalctl，通过 `journalctl --user -u local-ops-health` 查看

## 3. 安全考量

- `.env` 文件不入库，仅提供 `.env.example`
- Docker compose 端口绑定优先用 127.0.0.1
- 安全扫描检测弱密码、暴露端口、EOL 软件
- 敏感文件权限检查

---

## 4. 最新优化记录

### 统一日志库 (lib-common)

- 新增 `scripts/lib/lib-common.sh`，提供统一的彩色日志函数（`log_info`、`log_success`、`log_warn`、`log_error`）、结构化日志 `log_struct` 与全局错误捕获 `error_trap`。
- 所有入口脚本（`docker-apps.sh`、`health-check.sh`、`security-scan.sh`、`pkg.sh` 等）已改为 `source "$PROJECT_ROOT/scripts/lib/lib-common.sh"`，不再自行重复定义日志。

### 项目根路径修正

- 为兼容工作区根目录与项目子目录结构（本仓库位于 `LOCALOPS_ROOT`），在每个脚本中加入以下代码块（示例）：

```bash
SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
# Adjust for workspace layout where the project resides in a subdirectory
if [[ ! -d "$PROJECT_ROOT/scripts" && -d "$PROJECT_ROOT/local-ops/scripts" ]]; then
  PROJECT_ROOT="$PROJECT_ROOT/local-ops"
fi
INVENTORY="$PROJECT_ROOT/inventory/local.yaml"
```

### CI / 自动化流水线

- 新增 GitHub Actions 工作流 `.github/workflows/ci.yml`，实现：
  - 使用 ShellCheck 对所有 Bash 脚本进行 lint；
  - 使用 Bats 运行项目自带的 `tests/run-tests.sh`；
  - 使用 Trivy 对 `docker/*/compose.yaml` 中声明的镜像执行 HIGH/CRITICAL 级别的 CVE 扫描；
  - 自动上传检测报告（`shellcheck.txt`、`bats-*.xml`、`trivy-*.txt`）。

### 安全扫描增强

- 在 `scripts/security-scan.sh` 中加入 `scan_image_vulns` 函数，使用 `trivy` 对运行中的 Docker 镜像进行高危 / 致命漏洞扫描，并通过 `log_struct "local-ops-vuln"` 输出结构化审计日志。

（其余原有章节如核心流程、模块划分、数据流、错误处理与日志等保持不变。）
