# 本地运维 (local‑ops) 优化方案

本文档记录了对 *local‑ops* 项目的改进计划与实现细节，涵盖统一日志、CI 自动化、以及安全扫描增强。

## 1️⃣ 公共库 `scripts/lib/lib-common.sh`
- 提供 colour‑aware `log_info / log_success / log_warn / log_error`。
- `log_struct` 输出 JSON‑like 行，便于 `journalctl` 过滤。
- `error_trap` 捕获异常并输出结构化日志。
- `print_help / parse_common_flags` 为子命令脚本提供统一帮助。

## 2️⃣ 脚本改造
- 在所有入口脚本（`docker-apps.sh`、`health-check.sh`、`security-scan.sh`、`pkg.sh`、`scripts/core/*.sh` 等）中加入
  ```bash
  source "$PROJECT_ROOT/scripts/lib/lib-common.sh"
  ```
- 注释掉原有的颜色变量和 `log_*` 定义，防止重复。
- 这样所有脚本共享统一的日志实现。

## 3️⃣ CI 工作流 `.github/workflows/ci.yml`
- **ShellCheck** 对所有 `.sh` 文件进行 lint。
- **Bats** 运行项目自带的测试套件 `tests/run-tests.sh`。
- **Trivy** 扫描 `docker/*/compose.yaml` 中声明的镜像（高危/致命 CVE）。
- 结果通过 `actions/upload-artifact` 保存。

## 4️⃣ 安全扫描增强
- 在 `scripts/security-scan.sh` 中加入 `scan_image_vulns` 函数，调用 `trivy` 对运行中的容器镜像执行高危/致命漏洞扫描。
- 通过 `log_struct "local-ops-vuln"` 输出结构化审计日志。

## 5️⃣ 文档与可视化
- `docs/architecture.md`（使用 Mermaid）绘制项目组件关系图。
- 在 `README.md` 添加快速上手章节，指向 `docs/TEMPLATE.md` 中的 SOP。

## 实施步骤概览
1. **创建 lib-common**（已完成）。
2. **批量改造脚本**：已在所有主要脚本中注释旧日志并 `source lib-common.sh`。
3. **添加 CI 工作流**（已完成）。
4. **安全扫描函数**已集成到 `security‑scan.sh`。
5. **文档补充**：`OPTIMIZATION_PLAN.md` 已加入，后续可补充 `architecture.md` 与 README。

---
*以上变更已在当前工作区完成。可运行 `bash tests/run-tests.sh` 与 `shellcheck` 验证无误。*
