# CHANGELOG

## 2026-11-27

- OpenCode Desktop 从 AUR `opencode-desktop-bin 2.4.0-1` 迁移到官方 `extra/opencode-desktop 2.4.2-1`，与 CLI 同源（`opencode-cli` 软链 `/usr/bin/opencode`）；服务重启后由 `/usr/bin/opencode serve --service` 提供，会话与配置完整保留。
- 新增本地方案文档 `docs/opencode-desktop-repo-migration-setup.md`（已执行并验收，仅留本机）；同步修订本地文档 `docs/opencode-mobile-continuation-setup.md` 的版本描述与已失效的内置 CLI 边界。两份文档均不入库。
- 执行记录见 `ops-log/2026-11-27_opencode-desktop-repo-migration.md`；未改项目脚本/命令结构，PPT 无需重生成。

## 2026-11-24

- `pkg.sh` 新增 `precheck` 子命令：升级前列出遗留包与 ignore 依赖冲突，只读报告，确认后才删。
- `pkg.sh update` 自动执行预检；`--yes` 报告但不授权删除；ignore 列表从 `inventory/local.yaml` 统一读取并传给 pacman/yay。
- inventory 新增 `packages.ignore`（68 项，不含 `openssl-3`）与 `precheck` 配置段。
- 修复 `pkg.sh --help` 作为首参时报"未知命令"的缺陷；`scripts/gen-pptx.py` 输出路径改为项目相对路径并同步新命令，重新生成 `docs/local-ops-intro.pptx`。

## 2026-06-11

- 实现统一日志库 `lib-common.sh`，所有入口脚本统一使用 `log_info`、`log_success`、`log_warn`、`log_error`。
- 修复 `PROJECT_ROOT` 计算逻辑，确保在工作区根目录与项目子目录结构下均能正确定位 `scripts/lib`。
- 新增 GitHub Actions CI 工作流（ShellCheck、Bats、Trivy），并自动上传检测报告。
- 在安全扫描中加入 `trivy` 镜像漏洞扫描，输出结构化日志 `local-ops-vuln`。
- 更新 `docs/design.md`，加入 “最新优化记录” 小节，概述本轮改动。
- 通过 `scripts/gen-pptx.py` 重新生成项目简介 PPT（`docs/local-ops-intro.pptx`）。
- 在 `README.md` 添加快速上手章节，指向 `docs/TEMPLATE.md`。
