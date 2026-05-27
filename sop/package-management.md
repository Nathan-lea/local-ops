# SOP: 包管理

## 目的

通过声明式 inventory 管理系统软件包，确保包状态与声明一致。

## 适用范围

- 环境：local-host 工作站（Arch Linux / EndeavourOS）
- 包类型：官方仓库包（pacman）+ AUR 包（yay）

## 前置条件

- [ ] inventory/local.yaml 已存在
- [ ] pacman 和 yay 可用

## 操作步骤

### 新增软件包

```bash
# 1. 编辑 inventory，在对应列表中添加包名
vim inventory/local.yaml

# 2. 预览变更
./scripts/pkg.sh diff

# 3. 执行同步
./scripts/pkg.sh sync
```

### 删除软件包

```bash
# 1. 编辑 inventory，从列表中移除包名
# 2. 预览删除
./scripts/pkg.sh diff --prune
# 3. 确认并执行
./scripts/pkg.sh sync --prune
```

### 初始化新机器

```bash
# 1. 从当前系统生成 inventory
./scripts/pkg.sh bootstrap

# 2. 审阅生成的列表
vim inventory/local.yaml

# 3. 以后在新机器上 sync 即可复现环境
```

### 全系统更新

```bash
./scripts/pkg.sh update
```

## 验证清单

- [ ] `./scripts/pkg.sh diff` 显示无差异
- [ ] 系统功能正常

## 回滚方案

- 新增包：`sudo pacman -Rns <包名>`
- 删除包：重新添加到 inventory 后 `./scripts/pkg.sh sync`
- 更新回滚：`sudo downgrade <包名>`
