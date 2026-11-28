# AUR 审计报告目录

`scripts/security/aur-audit.sh` 的审计结果落盘位置。每次 `check` / `scan` / `gate` 内部**实际执行**单包审计时会写一份 JSON 快照；同一结果另存到 `~/.cache/local-ops/aur-audit/<pkg>.json` 作为缓存（TTL 由 `security.aur_audit.cache_ttl_hours` 控制，`--no-cache` 强制刷新）。缓存命中时脚本直接复用缓存结果并提前返回（见 `aur-audit.sh` 的 `aur_check_one`），**不重写报告**，因此 `checked_at` 也沿用缓存中的旧值。

## 文件命名

```
reports/aur-audit/YYYY-MM-DD_<包名>.json
```

例如 `reports/aur-audit/2026-11-28_demo-safe.json`。文件名只携带日期；精确到秒的审计时间（ISO-8601，含时区偏移）保存在 JSON 的 `checked_at` 字段。同名包当天重新审计会覆盖当天快照（缓存命中时不重写，见上）。

## JSON 字段

| 字段 | 类型 | 说明 |
|------|------|------|
| `package` | string | 包名（优先取 PKGBUILD `pkgname`，其次 RPC `Name`；两者均为空时由 shell 层回填为请求包名） |
| `version` | string | 版本（优先 `.SRCINFO` 的 `pkgver-pkgrel`，其次 PKGBUILD，最后 RPC `Version`） |
| `checked_at` | string | 审计时间戳，ISO-8601 含时区偏移（如 `2026-11-28T12:34:56+08:00`）；由审计脚本在写盘前注入，缓存与报告中的结果一致 |
| `score` | integer | 命中规则累计分，封顶 100 |
| `verdict` | string | `ALLOW`（< 30 且无严重项）/ `REVIEW`（30 ≤ score < 60）/ `BLOCK`（≥ `block_score` 或命中 P1/P9 或双数据源不可用） |
| `findings` | array | 命中规则列表，见下表 |
| `metadata_status` | string | `available` / `unavailable`（AUR RPC 元数据是否取得） |
| `source_status` | string | `available` / `unavailable`（PKGBUILD 是否取得） |

`findings[]` 每项：

| 字段 | 类型 | 说明 |
|------|------|------|
| `id` | string | 规则编号（M1–M4 元数据，P1–P9 PKGBUILD，D1 依赖闭包，UNKNOWN_SOURCE 状态标记） |
| `severity` | string | `critical`（P1/P9）/ `warning`（M*、P* 其余规则、`UNKNOWN_SOURCE`）/ `high`（D1：依赖闭包深度 ≤2 中存在被拦截包）/ `info`（D1：依赖深度 >2，仅提示不拦截） |
| `message` | string | 中文规则说明 |
| `evidence` | string | 命中原文片段，截断至 120 字符；`UNKNOWN_SOURCE` 为 `PKGBUILD=<unavailable>` |

**闸门升级规则**：RPC 可用但 PKGBUILD 不可用时，`UNKNOWN_SOURCE` 的 JSON `verdict` 为 `REVIEW`（spec 第 90 行），但 `gate` 按 BLOCK 处理并要求 `/dev/tty` 显式确认；无 tty 默认拒绝。若 RPC 与 PKGBUILD **双源均不可用**，分析器直接判 `BLOCK`，同样带 `UNKNOWN_SOURCE` finding。依赖闭包中出现 BLOCK 包时，顶层包记录 `D1`（`severity: high`）并被跳过；深度 >2 的依赖仅记录 `D1`（`severity: info`），不拦截。

## 保留策略

- 报告是**审计快照**，供事后追溯"当时为什么放行/拦截"：不要手工改写内容；非缓存命中的重新审计会覆盖当天同名快照。
- 建议保留 **90 天**；目前**没有内置自动清理**，超期后手工清理（先预览再删除）：

  ```bash
  find reports/aur-audit -type f -name '*.json' -mtime +90 -print    # 预览
  find reports/aur-audit -type f -name '*.json' -mtime +90 -delete   # 确认后删除
  ```

- 目录中的报告未被 `.gitignore` 排除，可以随仓库提交；提交前确认 `evidence` 中不含本机敏感路径或令牌（PKGBUILD 为公开上游文本，通常不含）。
- 缓存目录 `~/.cache/local-ops/aur-audit/` 属临时数据，可随时删除；删除后下次审计重新拉取 RPC / PKGBUILD。

## 相关命令

```bash
./scripts/security/aur-audit.sh check <包名> [--json] [--no-cache]
./scripts/security/aur-audit.sh scan [--json]
./scripts/security/aur-audit.sh gate --out <TSV> <包名>...     # 由 pkg.sh 内部调用
```

配置见 `inventory/local.yaml.example` 的 `security.aur_audit` 段，完整方案见 `docs/aur-audit-setup.md`。
