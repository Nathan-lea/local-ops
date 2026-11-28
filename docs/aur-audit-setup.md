# AUR 包安全审计功能 方案

> **状态**: 已执行
> **创建日期**: 2026-11-28

## 目标

为 AUR 包提供一个**装前可查、平时可体检、安装时强制拦截**的审计工具 `scripts/security/aur-audit.sh`，让"这个 AUR 包能不能装"有据可依。

三个使用场景：

1. **装前单包审计**：`aur-audit.sh check <包名>` —— 输出风险评分、命中规则、结论（ALLOW / REVIEW / BLOCK）。
2. **已装 AUR 包体检**：`aur-audit.sh scan` —— 扫描本机 `pacman -Qm` 的所有 AUR 包，发现维护者失联、包过期、上游异常。
3. **安装流程闸门**：`pkg.sh sync` / `pkg.sh update` 前置调用，**默认拦截高风险包；用户明确确认才安装，否则跳过该包**。

## 非目标 / 反目标

- **不执行** PKGBUILD（不 `source`、不 `makepkg`），只做静态读取与文本分析。
- 不自动卸载任何包；不扫描官方仓库包；不承诺 100% 检出恶意代码。
- 不能让误报把 AUR 安装彻底卡死：必须有白名单和可调阈值。
- `--yes/-y` **不得**绕过安全闸门；绕过必须显式使用 `--allow-aur-risk`。

## 前置条件

- [ ] 用户确认本方案（AGENTS.md：一次性操作需方案 → 确认 → 执行 → 日志）
- [ ] `curl`、`jq`、`python3`（含 `yaml` 模块）、`yay`、`shellcheck` 均在本机可用（已核实）
- [ ] AUR RPC (`aur.archlinux.org/rpc/v5`) 可访问；不可访问时按"元数据不完整"降级处理

## 影响范围

| 对象 | 变更 |
|------|------|
| `scripts/security/aur-audit.sh` | 新增，纯只读审计脚本 |
| `scripts/pkg.sh` | `cmd_sync` / `cmd_update` 增加闸门钩子（行为变化：高风险包会被拦下） |
| `inventory/local.yaml.example` | `security.aur_audit` 配置段（阈值、白名单、超时） |
| `reports/aur-audit/` | 新增审计报告目录（JSON，可入库） |
| `docs/local-ops-intro.pptx` | 命令结构变更后按 AGENTS.md 重新生成 |

## 设计规格

### 1. 子命令与数据流

```
aur-audit.sh check <pkg> [--json] [--no-cache]
    → AUR RPC 元数据 + yay -G 下载 PKGBUILD 到临时目录
    → 静态分析 → 评分 → 结论 → 报告 JSON + 终端摘要

aur-audit.sh scan [--json]
    → pacman -Qm 列出已装 AUR 包 → 逐个 check → 汇总表格

aur-audit.sh gate --out <file> <pkg>...        # 供 pkg.sh 内部调用
    → 对每个包审计；BLOCK 的包在 /dev/tty 交互确认
    → 通过的包名写入 --out 文件；未确认的跳过
    → 无 tty（非交互）时一律视为未确认 → 跳过（安全默认）
```

**gate 契约（明确化）**：

- `--out` 文件为 TSV，每行 `包名<TAB>结论<TAB>分数<TAB>跳过原因`（原因留空表示通过）；完整命中规则与证据见对应 JSON 报告。这样 `pkg.sh` 既能过滤安装列表，也能把跳过包写入 `LOG_SUMMARY`。
- 退出码：`0` = 审计流程正常完成（含全部跳过，终端打印 WARN 摘要）；`3` = 审计器本身故障（脚本缺失/配置解析失败/所有数据源不可达）。`pkg.sh` 捕获 `3` 时**跳过全部 AUR 安装/升级**并记 ERROR（fail-closed），不中断 pacman 官方包流程，最终退出码保持 0 但摘要标明失败。
- `--yes` 不抑制闸门提示：提示始终走 `/dev/tty`，无 tty 则默认拒绝。

### 2. 评分规则（分值可配置，总分封顶 100）

| ID | 检查项 | 分值 |
|----|--------|------|
| M1 | AUR 标记 out-of-date | +15 |
| M2 | 维护者 orphan / 无维护者 | +20 |
| M3 | 票数 <2 且流行度 <0.1 | +10 |
| M4 | 超过 365 天未更新 | +10 |
| P1 | PKGBUILD 含 `curl … \| bash/sh`、`wget … \| sh` | +30（严重） |
| P2 | PKGBUILD 含 `sudo` / 提权命令 | +20 |
| P3 | `rm -rf` 指向绝对路径或 `$HOME` 之外 | +25 |
| P4 | `chmod 4755` / SUID、`chown root` | +25 |
| P5 | VCS 来源未固定 commit（`git+https://…` 无 `?rev=`） | +15 |
| P6 | 来源域名不在 `trusted_domains` 列表 | +15 |
| P7 | 远程来源缺少有效校验和（支持 makepkg 的 `md5sums`/`sha1sums`/`sha224sums`/`sha256sums`/`sha384sums`/`sha512sums`/`b2sums`，含 `sha512sums[0]=...` 索引赋值；`('SKIP')` 视为"已声明跳过"，仅 VCS 来源豁免，其余按缺失计） | +20 |
| P8 | 构建期执行外部脚本（`bash port.sh`、`node patch.cjs` 等） | +20 |
| P9 | 混淆手法（`eval`、base64 解码后执行） | +30（严重） |
| D1 | AUR 依赖闭包（深度 ≤2）中存在 BLOCK 包 | +15 |

**依赖闸门**（用户确认：递归闸到深度 2）：`gate` 不仅审顶层包，还递归审计其 **AUR 依赖闭包至 2 层**；任一依赖被判 BLOCK 或用户拒绝确认，**连同顶层包一起跳过**。深度 >2 的依赖仅在报告中提示风险，不再递归拦截。官方仓库依赖不审计（由 pacman 签名与仓库信任链覆盖）。依赖审计结果同样走缓存。

**结论判定**：

- `ALLOW`：score < 30 且无严重项
- `REVIEW`：30 ≤ score < 60
- `BLOCK`：score ≥ 60 或命中任一严重项（P1/P9）或元数据/源码完全无法取得（UNKNOWN）
- 阈值 `block_score` 可在 inventory 调整
- `UNKNOWN_SOURCE`（RPC 成功但 `yay -G` 拉不到 PKGBUILD）：结论标 REVIEW 且标记 `source: unavailable`，但闸门按 BLOCK 同样处理——无法审源码就必须确认
- `P6` 的可信域名列表见配置 `trusted_domains`；`P7` 对 VCS 来源（含 `git+` 源或包名 `-git` 结尾）不做 SKIP 惩罚

### 3. 配置（`inventory/local.yaml.example` 与本机 `inventory/local.yaml` 同步添加）

```yaml
security:
  aur_audit:
    enabled: true
    block_score: 60
    max_dep_depth: 2
    cache_ttl_hours: 24
    request_timeout_seconds: 15        # curl / RPC 单次超时
    trusted_domains:                   # P6 白名单，可增补常用厂商域名
      - github.com
      - gitlab.com
      - aur.archlinux.org
      - codeberg.org
    allow: []                          # 包名白名单：跳过闸门但保留报告
```

- 配置段缺失或字段不全时按上述默认值运行并打印 WARN（fail-closed，不静默放行）。
- `inventory/local.yaml` 是本机唯一真相源，实施时与示例模板同步添加该段（属一次性配置变更，纳入本次方案确认范围）。

### 4. 输出与缓存

- 报告：`reports/aur-audit/YYYY-MM-DD_<pkg>.json`，含包名、版本、分数、命中规则（含证据片段）、结论、时间戳。
- 缓存：`~/.cache/local-ops/aur-audit/<pkg>.json`，默认 TTL 24 小时；`--no-cache` 强制刷新。
- AUR RPC 失败时：保留本地 PKGBUILD 分析结果，结论标注 `metadata: unavailable`；若两者都失败则置 UNKNOWN → BLOCK。

### 5. `pkg.sh` 集成细节

- `cmd_sync`：在安装 AUR 包之前，对 `to_install_aur` 调用 `gate`；读 TSV 输出，未确认的包从安装列表移除，并写入 `LOG_SUMMARY`。
- `cmd_update`：闸门放在 `pacman -Syu` **之后**（保证包数据库新鲜）、`yay -Syu` **之前**。用 `yay -Quq` ∩ `pacman -Qm` 得到待升级 AUR 包，调用 `gate`；未确认的包仅追加到 **yay** 的 `--ignore <pkg>`（不传给 `pacman -Syu`，避免破坏官方依赖解析）。升级后用 `pacman -Qm` 复核被忽略包版本；若仍被作为依赖升级则记 ERROR 并令 update 失败（fail-closed 提示）。
- 闸门在 `/dev/tty` 上交互提示：`高风险包 <pkg> (score=N)，确认仍要安装？[y/N]`；默认 N。
- 显式 `--allow-aur-risk` 可整体跳过闸门（记录 WARN 日志），`--yes` 不具此效力。
- 脚本不存在或配置 `enabled: false` 时保留原有行为；但审计器存在且返回退出码 3 时跳过 AUR 安装/升级并记录 ERROR。
- 全部被跳过的非交互运行仍返回 0（不破坏自动化），但输出醒目 WARN 且 `LOG_SUMMARY` 写明"全部跳过"。

## 实施步骤

### 1. 配置模板与目录

在 `inventory/local.yaml.example` 和本机 `inventory/local.yaml`（真相源）同步增加 `security.aur_audit` 段；创建 `reports/aur-audit/` 及说明。

### 2. 实现 `scripts/security/aur-audit.sh`

按项目规范：`set -euo pipefail`、source `lib-common.sh`/`lib-util.sh`/`lib-yaml.sh`、子命令模式、AUR RPC 用 `curl`+`jq`、PKGBUILD 静态分析用 Python3（不执行）。临时目录用 `mktemp -d`，退出时清理。

### 3. 集成 `scripts/pkg.sh`

在 `cmd_sync` / `cmd_update` 的 AUR 安装路径前插入闸门调用；新增 `--allow-aur-risk` 参数解析；保持 `--prune` 语义不变。

### 4. 验证与文档

对 1 个低风险包（如 `yay`）和 1 个人造高风险 PKGBUILD fixture 做端到端验证；跑 `shellcheck`；更新 `docs/local-ops-intro.pptx`；执行后写 `ops-log/YYYY-MM-DD_aur-audit.md`。

## 验证清单

- [ ] `aur-audit.sh check yay` 返回 ALLOW 或 REVIEW，报告 JSON 含规则与证据
- [ ] 人造含 `curl | bash` 的 PKGBUILD 被判 BLOCK（P1 +30 且严重项）
- [ ] `scan` 能列出本机全部已装 AUR 包并逐个出结论
- [ ] `pkg.sh sync` 遇 BLOCK 时提示确认；输入 N 后该包被跳过、其他包照常安装
- [ ] 顶层包依赖链中深度 ≤2 的 AUR 包被判 BLOCK 时，顶层包也被跳过；深度 3 仅报告提示
- [ ] 非交互环境（无 tty）下 BLOCK 包一律跳过
- [ ] `--yes` 不能绕过闸门；`--allow-aur-risk` 能绕过且记录 WARN
- [ ] 无网络时给出 UNKNOWN/BLOCK 且不崩溃、`mktemp` 目录被清理
- [ ] `shellcheck scripts/security/aur-audit.sh scripts/pkg.sh` 无新增错误

## 回滚方案

```bash
# 1) 移除新脚本与报告目录
rm -f scripts/security/aur-audit.sh
rm -rf reports/aur-audit

# 2) 撤销 pkg.sh 的闸门钩子（若已提交，用 git 精确还原）
git diff -- scripts/pkg.sh
git checkout -- scripts/pkg.sh    # 仅在确认只需撤销本次改动时

# 3) inventory 配置段删除（无副作用，脚本忽略未知字段）
```

## 备注

### 我已做出的决定（非用户明确要求，可推翻）

- 闸门默认 BLOCK、默认拒绝、不自动安装；`--yes` 不绕过。
- 更新流程对被拒包使用 `yay --ignore` 逐个排除，而非阻断整个升级。
- 严重规则 P1/P9 直接 BLOCK，不受阈值调整影响（防误配置）。
- UNKNOWN（网络与本地源码都拿不到）按 BLOCK 处理。
- gate 用 TSV 传结果、退出码 3 表示审计器故障（fail-closed 跳过 AUR 操作）；`--yes` 不抑制闸门提示。
- `update` 只对 yay 用 `--ignore`，并在升级后复核被忽略包版本。
- 配置段缺失时按默认安全值运行（不静默放行）；`request_timeout_seconds: 15`。
- P6 可信域名初始列表为 GitHub/GitLab/AUR/Codeberg，可在 inventory 增补厂商域名；P7 对 VCS 来源的 `('SKIP')` 不罚分。

### 风险与限制

- AUR RPC 可能限流，缓存必需；分析仅基于 PKGBUILD 文本，无法检测编译后的二进制行为。
- 白名单与阈值是误报的主要逃生阀，需要在实际使用中调校。
