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
