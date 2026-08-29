# local-ops — 本地工作站自动化运维

> EndeavourOS (Arch Linux) 工作站的声明式配置管理与自动化运维工具。

## 目录结构

| 目录 | 用途 |
|------|------|
| `inventory/` | 声明式配置清单（唯一真相源） |
| `scripts/` | 运维脚本（包管理、Docker、健康检查、安全扫描） |
| `docker/` | Docker Compose 应用定义 |
| `systemd/` | systemd 定时器单元 |
| `sop/` | 标准操作流程 |
| `ops-log/` | 变更记录 |
| `docs/` | 设计文档 |

## 快速导航

| 我要做什么 | 命令 |
|-----------|------|
| 查看包差异 | `./scripts/pkg.sh diff` |
| 同步包到声明状态 | `./scripts/pkg.sh sync` |
| 全系统更新 | `./scripts/pkg.sh update` |
| 初始化 inventory | `./scripts/pkg.sh bootstrap` |
| 启动 Docker 应用 | `./scripts/docker-apps.sh up` |
| 查看应用状态 | `./scripts/docker-apps.sh ps` |
| 运行健康检查 | `./scripts/health-check.sh` |
| 运行安全扫描 | `./scripts/security-scan.sh` |

## 前置条件

- Arch Linux / EndeavourOS
- `pacman` + `yay`（AUR 助手）
- `yq`（YAML 解析，`yay -S yq`）
- `docker` + `docker compose`

## 设计原则

1. **声明式** — `inventory/local.yaml` 是唯一真相源，描述"系统应该是什么状态"。该文件已被 `.gitignore` 忽略、仅留本机，不进入远程仓库；请由 `inventory/local.yaml.example` 复制生成并按本机修改。
2. **幂等** — 所有脚本可安全重复运行
3. **最小破坏** — 默认只添加不删除，删除需 `--prune` 显式启用
4. **可审计** — 所有变更记录到 `ops-log/`

## 环境信息

| 项目 | 值 |
|------|------|
| 主机名 | local-host |
| 系统 | EndeavourOS (Arch Linux) |
| 用户 | owner |
| 包管理 | pacman + yay |

## 运维公约

详见 [CLAUDE.md](CLAUDE.md)。
