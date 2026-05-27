# local-ops — 运维公约

## 核心流程：设计 → 确认 → 执行 → 记录

所有**一次性操作**（安装/部署/配置/修改特定软件）必须走此流程：

| 步骤 | 产出 | 说明 |
|------|------|------|
| **1. 设计** | `docs/<software>-setup.md` | 用 `docs/TEMPLATE.md` 写方案：目标、前置条件、步骤、回滚 |
| **2. 确认** | 用户回复"可以执行" | 等待用户审阅确认方案无误 |
| **3. 执行** | 系统状态已变更 | 严格按照方案步骤操作 |
| **4. 记录** | `ops-log/<date>_<software>-<action>.md` | 用 `ops-log/TEMPLATE.md` 记录，必须引用方案文件 |

**例外**：日常运维（`pkg.sh sync`、`docker-apps.sh up`、`health-check.sh` 等）不需要设计方案，但破坏性操作（`--prune`、新增/删除应用）仍需记录 ops-log。

## 安全准则

- **禁止**在项目中保存任何密码、密钥、Token（`.env`、`.key`、`.pem`）
- **禁止**硬编码敏感信息到 compose.yaml 或脚本
- **禁止**提交 `.env` 到版本控制；仅提供 `.env.example`
- Docker 密钥通过 `.env` 注入（被 `.gitignore` 排除）

## 设计原则

- **声明式**：`inventory/local.yaml` 是唯一真相源。编辑它 → 运行对应脚本
- **幂等**：所有脚本可安全重复运行
- **最小破坏**：默认只添加不删除；`--prune` 需显式启用 + 交互确认

## 脚本约定

- `set -euo pipefail`
- 子命令模式：`<script>.sh <command> [options]`
- 共享库位于 `scripts/lib/`，通过 `source` 引入
  - `lib-yaml.sh` — YAML 解析（Python 3，非 yq）
  - `lib-util.sh` — 日志/颜色/确认/通知
  - `lib-env.sh` — 环境预检
- 日志函数：`log_info`、`log_success`、`log_warn`、`log_error`

## 模块结构

| 路径 | 说明 |
|------|------|
| `scripts/core/` | 核心：pkg、docker、health、security |
| `scripts/health/` | 健康检查子模块（磁盘/内存/CPU/GPU/IO） |
| `scripts/security/` | 安全扫描子模块（防火墙/端口/审计/rootkit） |
| `scripts/storage/` | 存储管理（磁盘/备份/清理） |
| `scripts/network/` | 网络管理（接口/防火墙规则） |
| `scripts/system/` | 系统管理（内核/服务/用户） |
| `scripts/monitor/` | 性能监控与告警 |
| `scripts/lib/` | 共享库 |

## 目录结构

```
local-ops/
├── inventory/local.yaml    # 声明式配置清单（唯一真相源）
├── scripts/                # 运维脚本
├── docker/<name>/          # Docker Compose 应用
├── systemd/                # systemd 定时器
├── sop/                    # 标准操作流程
├── ops-log/                # 变更日志
├── docs/                   # 部署/配置方案
├── backup/                 # 备份目标占位
└── tests/                  # 测试
```

## 系统定时器

- `systemctl --user` 作用域（非系统级）
- 健康检查：每小时第 37 分钟
- 安全扫描：每天 03:17
- 查看日志：`journalctl --user -u local-ops-health -f`

## 运维日志规范

- 命名：`ops-log/YYYY-MM-DD_<描述>.md`
- **必须记录**：包批量变更（`--prune`）、Docker 应用新增/删除/迁移、系统配置变更、安全补丁
- **必填字段**：变更前状态、回滚方案、参考方案（如有）
