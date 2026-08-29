# CHANGELOG

## 2026-06-11

- 实现统一日志库 `lib-common.sh`，所有入口脚本统一使用 `log_info`、`log_success`、`log_warn`、`log_error`。
- 修复 `PROJECT_ROOT` 计算逻辑，确保在工作区根目录与项目子目录结构下均能正确定位 `scripts/lib`。
- 新增 GitHub Actions CI 工作流（ShellCheck、Bats、Trivy），并自动上传检测报告。
- 在安全扫描中加入 `trivy` 镜像漏洞扫描，输出结构化日志 `local-ops-vuln`。
- 更新 `docs/design.md`，加入 “最新优化记录” 小节，概述本轮改动。
- 通过 `scripts/gen-pptx.py` 重新生成项目简介 PPT（`docs/local-ops-intro.pptx`）。
- 在 `README.md` 添加快速上手章节，指向 `docs/TEMPLATE.md`。
