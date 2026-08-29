# 磁盘清理方案

> **状态**: 待审阅
> **创建日期**: 2026-06-19

## 目标

- 清理系统磁盘空间，包括 Pacman 缓存、journald 日志、用户 `~/.cache`、孤立的 AUR 包、Docker 悬空镜像等，恢复可用磁盘容量。

## 前置条件

- [ ] 确认当前磁盘使用情况（可通过 `./scripts/storage/cleanup.sh status` 查看）
- [ ] 已安装 `paccache`（`pacman-contrib` 包）以清理 Pacman 缓存（如未安装将在脚本中提示安装）
- [ ] 若使用 AUR，已安装 `yay`（可选）
- [ ] Docker 已运行（如需要清理 Docker 镜像）

## 影响范围

- 受影响的仅是本机磁盘的缓存文件和日志，不会影响业务数据或配置文件。
- 清理后可能需要重新下载已删除的 Pacman 包或 AUR 包的更新文件。

## 实施步骤

### 1. 预览清理操作（dry‑run）

```bash
./scripts/storage/cleanup.sh dry-run
```

验证方法：确保输出列出即将删除的 Pacman 包、日志大小以及 Docker 镜像列表，确认没有误删业务文件。

### 2. 执行实际清理（run）

```bash
./scripts/storage/cleanup.sh run
```

验证方法：脚本结束后再次运行 `./scripts/storage/cleanup.sh status`，检查各项缓存大小已显著下降。

## 验证清单

- [ ] `./scripts/storage/cleanup.sh status` 显示的 Pacman 缓存、journald 日志、`~/.cache` 大小均比执行前小。
- [ ] `docker image prune` 已成功删除悬空镜像（如有）。

## 回滚方案

> **注意**：此操作主要删除缓存和日志，一般无需回滚。若误删重要数据，可通过以下方式恢复：

```bash
# 若误删了已缓存的 Pacman 包，重新同步即可
sudo pacman -Syu

# 若误删了 Docker 镜像，可通过镜像仓库重新 pull
docker pull <image_name>
```

## 备注

- 脚本会自动读取 `inventory/local.yaml` 中的 `storage.cleanup.journald_max_use` 配置，默认上限为 500M。
- 如需自定义保留的 Pacman 包版本数，可编辑脚本中的 `paccache -rk3` 参数（3 表示保留最近 3 版）。

### 最新优化记录

（此处留空，后续如有改动可记录）
