# susconn 工具集接入 local-ops 框架方案

> **状态**: 已执行
> **创建日期**: 2026-07-14
> **执行日期**: 2026-07-14

## 目标

将新迁移到 `susconn/` 的可疑连接排查/取证/隔离工具集纳入 local-ops 的声明式管理体系：

1. **代码质量**：修复 ShellCheck 警告与一个真实评分逻辑 bug，并补 IPv6 处理。
2. **真相源登记**：在 `inventory/local.yaml` 新增 `local_tools:` 段，声明 susconn 的脚本、依赖与 root 要求。
3. **框架接入**：新增 `scripts/security-tools.sh`，以 inventory 为唯一真相源，提供 `status`/`run` 子命令，使工具可被统一管理、状态校验。
4. **文档衔接**：在 `AGENTS.md` 快速参考表补充 susconn 用法。

## 前置条件

- [ ] 已确认 `susconn/` 位于仓库根目录（当前路径 `LOCALOPS_ROOT/susconn`）。
- [ ] 运行环境为 Linux，已安装 `iproute2`（`ss`）、`iptables`；`tcpdump`/`lsof` 为取证增强项（缺失时取证脚本降级跳过）。
- [ ] ShellCheck 已安装（用于 `security-tools.sh status` 的静态校验；缺失则跳过该项）。

## 影响范围

- 新增 1 个脚本 `scripts/security-tools.sh`（只读 + 透传执行，无系统副作用）。
- 修改 `inventory/local.yaml`（追加 `local_tools:` 段）与 `AGENTS.md`（补充参考）。
- **不修改** `susconn/` 现有脚本逻辑之外的任何运行系统；`susconn/isolate.sh`、`forensics.sh`、`handle.sh` 本身需 root，但仅在其被显式调用时生效。

## 实施步骤

### 1. 修复 susconn 代码问题

```bash
# 1a. scan.sh 多连接评分：改为两遍扫描（先统计每进程外连数，再评分）
#     当前 cnt["$pid"] 用的是运行中计数，只有第 5+ 条连接才触发 +2，前几条漏判。
#     修复：在 run() 第一遍填 cnt[]，第二遍再做 suspicious_score。
#
# 1b. lib.sh is_private 增加 IPv6 回环/链路本地：
#     在 PRIVATE_RE 增加 '\[::1\]'、'fe80:'、'fc' 等，并在匹配前对 pip 去中括号。
#
# 1c. handle.sh / isolate.sh 的 IP 匹配与抓包前剥离中括号：
#     pip="${pip#\[}"; pip="${pip%\]}" （仅当为 [..]:port 形式时）
#     forensics.sh 的 tcpdump host 参数同样剥括号；必要时改用 ip6tables。
#
# 1d. ShellCheck warning 修复：
#     handle.sh: $( ((CLEAN)) && echo --clean )  →  "$( ((CLEAN)) && echo --clean )"
#     isolate.sh: pids=($(printf ...))           →  mapfile -t pids < <(printf ... | sort -u)
```

验证方法：

```bash
cd susconn && for f in *.sh; do shellcheck "$f"; done   # 应无 warning/error
bash -n scan.sh && echo OK
```

### 2. inventory/local.yaml 追加声明段

在文件末尾追加：

```yaml
# --- 本地安全工具 ---
local_tools:
  - name: susconn
    description: "可疑连接排查/取证/隔离工具集"
    path: susconn
    scripts: [scan.sh, forensics.sh, isolate.sh, handle.sh, lib.sh]
    requires_root: [forensics.sh, isolate.sh, handle.sh]
    dependencies: [iproute2, tcpdump, lsof, iptables]
    shellcheck: true
```

### 3. 新增 scripts/security-tools.sh

子命令（参照 `docker-apps.sh` 的 inventory 驱动模式）：

- `status` — 读取 `local_tools`，逐项校验脚本文件存在且可执行；若 `shellcheck: true` 且 shellcheck 可用则对其做静态检查；输出 OK/WARN。
- `run <tool> [args...]` — 以仓库绝对路径透传执行对应工具（如 `security-tools.sh run susconn scan --watch`）。
- `-h|--help` — 帮助。

骨架：

```bash
#!/usr/bin/env bash
set -euo pipefail
PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INVENTORY="$PROJECT_ROOT/inventory/local.yaml"
source "$PROJECT_ROOT/scripts/lib/lib-yaml.sh"
source "$PROJECT_ROOT/scripts/lib/lib-util.sh"
source "$PROJECT_ROOT/scripts/lib/lib-common.sh"
init_logging "$@"
# get_tool_names / get_tool_field 用 yaml_list_objects / python3 取值（同 docker-apps.sh 写法）
```

### 4. AGENTS.md 快速参考补充

在「快速参考」表追加一行：

```
| 可疑连接排查 | `./scripts/security-tools.sh run susconn scan --watch` |
```

## 验证清单

- [ ] `shellcheck susconn/*.sh` 无 warning/error（已修 SC2046/SC2207 及逻辑 bug）。
- [ ] `python3 -c "import yaml; yaml.safe_load(open('inventory/local.yaml'))"` 解析通过。
- [ ] `./scripts/security-tools.sh status` 对 susconn 各脚本报 OK（可执行 + shellcheck 通过）。
- [ ] `./scripts/security-tools.sh run susconn scan` 正常输出外部连接表。
- [ ] `./scripts/security-tools.sh run susconn isolate <测试IP> --yes` 在测试环境双向 DROP 并 kill（仅测试用，需 root）。

## 回滚方案

```bash
# 移除新增脚本与 inventory 段（inventory 用 git 还原追加段）
git checkout inventory/local.yaml AGENTS.md
rm -f scripts/security-tools.sh
# susconn/ 工具集本身保留，属用户数据，不回滚
```

## 备注

- `susconn/` 保持独立工具集，不并入 `scripts/`，仅通过 `security-tools.sh` 以绝对路径驱动，避免破坏其相对 `lib.sh` 的 source 假设。
- IPv6 处理（步骤 1b/1c）属增强项；若时间有限可先合入步骤 1a/1d 的核心修复，IPv6 作为后续优化。
- `isolate.sh` 的 iptables 规则重启失效属预期；如需持久化由管理员用 `iptables-save`/netfilter 持久化机制处理，本方案不改。

### 最新优化记录

#### 代码审查结论（2026-07-14）
- ShellCheck error 级别全部通过；warning 级为 SC2046（handle.sh）与 SC2207（isolate.sh），已列入步骤 1d 修复。
- 真实逻辑 bug：scan.sh 多连接评分用运行中计数（见步骤 1a）；IPv6 封禁/抓包匹配缺失（见步骤 1b/1c）。
