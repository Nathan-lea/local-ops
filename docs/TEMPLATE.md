# <软件名> 部署/配置方案

> **状态**: 待审阅 / 已确认 / 已执行
> **创建日期**: YYYY-MM-DD

## 目标

<!-- 本次操作要达成什么目的 -->

## 前置条件

- [ ] 条件 1
- [ ] 条件 2

## 影响范围

<!-- 本次操作会影响哪些服务、数据、用户 -->

## 实施步骤

### 1. <步骤标题>

```bash
# 命令
```

验证方法：

### 2. <步骤标题>

...

## 验证清单

- [ ] 验证项 1
- [ ] 验证项 2

## 回滚方案

<!-- 必填：操作失败或结果不符合预期时如何恢复 -->

```bash
# 回滚命令
```

## 备注

<!-- 额外说明、注意事项 -->

### 最新优化记录

#### 统一日志库 (lib-common)
- 新增 `scripts/lib/lib-common.sh`，提供统一的彩色日志函数 (`log_info`、`log_success`、`log_warn`、`log_error`)、结构化日志 `log_struct` 与全局错误捕获 `error_trap`。
- 所有入口脚本已改为 `source "$PROJECT_ROOT/scripts/lib/lib-common.sh"`，不再自行重复定义日志。

#### 项目根路径修正
- 为兼容工作区根目录与项目子目录结构，在脚本中加入示例代码块。

#### CI / 自动化流水线
- 新增 GitHub Actions 工作流 `.github/workflows/ci.yml`，包括 ShellCheck、Bats、Trivy 等。

#### 安全扫描增强
- 在 `scripts/security-scan.sh` 中加入 `scan_image_vulns`，使用 `trivy` 扫描 Docker 镜像并记录结构化日志。

