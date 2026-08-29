# local-ops — AGENTS.md

## ⚠️ 进入项目自动执行

每次进入项目时，检查今天是否已执行过健康检查和安全扫描，如未执行则自动运行：

```bash
# 检查今天健康检查是否已运行
if ! journalctl SYSLOG_IDENTIFIER=local-ops-health -S today --no-pager 2>/dev/null | grep -q .; then
  ./scripts/health-check.sh
fi

# 检查今天安全扫描是否已运行
if ! journalctl SYSLOG_IDENTIFIER=local-ops-security -S today --no-pager 2>/dev/null | grep -q .; then
  ./scripts/security-scan.sh
fi
```

## 操作流程规范

所有**一次性操作**（安装/部署/配置/修改特定软件）必须走此流程：

1. **设计方案** → 写入 `docs/<software>-setup.md`（用 `docs/TEMPLATE.md`）
2. **等待用户确认** → 用户回复"可以执行"后才能操作
3. **按方案执行** → 严格按方案步骤操作
4. **记录日志** → 写入 `ops-log/<date>_<action>.md`（引用方案文件）

**例外**：日常运维命令（`pkg.sh sync/diff`、`docker-apps.sh up/ps/logs`、健康检查、安全扫描）无需方案，直接执行。

## 快速参考

| 任务 | 命令 |
|------|---------|
| 安装缺失包 | `./scripts/pkg.sh sync` |
| 预览变更 | `./scripts/pkg.sh diff` |
| 全系统更新 | `./scripts/pkg.sh update` |
| 启动应用 | `./scripts/docker-apps.sh up` |
| 应用状态 | `./scripts/docker-apps.sh ps` |
| 健康检查 | `./scripts/health-check.sh` |
| 可疑连接排查 | `./scripts/security-tools.sh run susconn scan --watch` |
| 安全工具状态 | `./scripts/security-tools.sh status` |
| 安全扫描 | `./scripts/security-scan.sh` |

## 架构

- **唯一真相源**：`inventory/local.yaml` — 所有脚本读取此文件确定期望状态。该文件已被 `.gitignore` 忽略，**仅留本机、不进入任何远程仓库**；请以 `inventory/local.yaml.example` 为模板复制生成：`cp inventory/local.yaml.example inventory/local.yaml`，再按本机环境修改。
- **无构建/测试/lint 系统** — 纯 Bash 脚本，无 package.json、Makefile 或 Python 项目。直接运行脚本。
- **YAML 解析**：`scripts/lib/lib-yaml.sh` 使用 **Python 3** 的 `yaml` 模块（非 `yq`）。所有脚本通过 `source` 引入此库。
- **容器名匹配**：`docker-apps.sh` 按精确名称匹配（`^name$` 正则）。Compose 的 `container_name:` 必须与 inventory 的 `name:` 一致。

## 约定

- 所有脚本使用 `set -euo pipefail`。
- 子命令模式：`<script>.sh <command> [options]`。
- 共享库位于 `scripts/lib/`：`lib-yaml.sh`、`lib-util.sh`、`lib-env.sh`。
- `bootstrap` 输出必须经用户审阅后才能成为真相源。
- `--prune`（破坏性）需要显式启用 + 交互确认。
- `.env` 文件被 gitignore；切勿提交。使用 `.env.example` 作为模板。
- 所有破坏性变更记录到 `ops-log/YYYY-MM-DD_<描述>.md`，附带回滚方案。
- **项目结构或命令变更时**，同步更新 `docs/local-ops-intro.pptx`（运行 `/tmp/gen_pptx.py` 重新生成）。

## systemd 定时器

- 用户级作用域：`systemctl --user`（非系统级）。
- 健康检查：每小时第 37 分钟。
- 安全扫描：每天 03:17。
- 日志查看：`journalctl --user -u local-ops-health -f`。

## Docker 应用

- 每个应用位于 `docker/<name>/compose.yaml`。
- 密钥通过 `.env` 文件注入（gitignore），位于应用目录下。
- 提供 `.env.example` 作为模板（无真实密钥）。
- 新增应用：创建 `docker/<name>/compose.yaml` → 在 inventory 中声明 → `docker-apps.sh up <name>`。

## 包管理

- 官方仓库：`sudo pacman -S`。
- AUR：`yay -S`（绝不用 `pacman` 装 AUR 包）。
- 孤立包清理：`pacman -Qdtq | sudo pacman -Rns -`。
