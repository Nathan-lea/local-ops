# SOP: Docker 应用管理

## 目的

通过声明式 inventory + docker compose 统一管理本地 Docker 应用。

## 适用范围

- 环境：local-host 工作站
- 应用：mysql、n8n、winboat（及其他自定义应用）

## 前置条件

- [ ] Docker 和 docker compose 已安装
- [ ] inventory/local.yaml 中已声明应用

## 操作步骤

### 新增 Docker 应用

```bash
# 1. 创建 compose 文件
mkdir -p docker/<appname>
vim docker/<appname>/compose.yaml

# 2. 创建 .env.example（如有敏感变量）
vim docker/<appname>/.env.example

# 3. 创建实际 .env（不入库）
cp docker/<appname>/.env.example docker/<appname>/.env
vim docker/<appname>/.env

# 4. 在 inventory 中声明
# 在 docker_apps 列表中添加:
#   - name: <appname>
#     enabled: true
#     compose_dir: docker/<appname>

# 5. 启动
./scripts/docker-apps.sh up <appname>
```

### 启停应用

```bash
# 启动所有 enabled 应用
./scripts/docker-apps.sh up

# 启动单个应用（忽略 enabled 状态）
./scripts/docker-apps.sh up n8n

# 停止应用
./scripts/docker-apps.sh down mysql

# 查看状态
./scripts/docker-apps.sh ps
```

### 更新应用镜像

```bash
# 更新单个应用
./scripts/docker-apps.sh renew mysql

# 更新所有 enabled 应用
./scripts/docker-apps.sh renew
```

### 迁移现有容器

如果容器是手动 `docker run` 创建的：

1. 检查现有容器配置：`docker inspect <container>`
2. 创建对应的 `docker/<name>/compose.yaml`
3. 创建 `.env` 文件存放敏感变量
4. 停止旧容器：`docker stop <container> && docker rm <container>`
5. 通过 compose 启动：`./scripts/docker-apps.sh up <name>`
6. 验证数据完整性

## 验证清单

- [ ] `./scripts/docker-apps.sh ps` 显示状态匹配 enabled 声明
- [ ] 应用功能正常
- [ ] 数据卷挂载正确

## 回滚方案

- 回退镜像版本：修改 compose.yaml 中的 image tag，然后 `docker-apps.sh renew <app>`
- 恢复容器：`docker-apps.sh up <app>`
