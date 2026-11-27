# pkg.sh 升级前预检 + ignore 统一治理方案

> **状态**: 待审阅
> **创建日期**: 2026-11-24
> **依据模板**: `docs/TEMPLATE.md`

## 目标

1. 为 `pkg.sh` 增加**升级前预检**（`precheck`），在升级前把两类坑摆到用户面前：
   - **遗留包**：已装但不在任何启用仓库、也不属于 AUR 依赖闭包的包（重点是 `lib32-*`，它们会把 64 位包锁死在旧版本）。
   - **误忽略的真依赖**：`packages.ignore` 中的包若正被其它包依赖（如 `openssl-3` 被 `python` 依赖），提前告警，避免解析器反复空转。
2. ignore 列表挪入 `inventory/local.yaml`，作为**唯一真相源**，由脚本统一读取、校验、传给 pacman/yay。
3. 两个入口都要：**每次 `pkg.sh update` 自动预检** + **独立的 `pkg.sh precheck` 命令**。
4. 严守底线：**只列清单、绝不自动删**；删除必须先展示清单、由用户逐项确认后再执行。

## 前置条件

- [x] 已确认当前系统状态：7 个锁版本的遗留包已被用户删除，`libarchive` 3.8.11-2 / `svt-av1` 4.3.0-1 / `python` 3.14.10-1 已就位
- [x] 已确认仍存在 68 个陈旧 `lib32-*` 包（其中 57 个不属于已声明 AUR 的依赖闭包），未来仍可能引发同类冲突
- [x] 已确认 `openssl-3` 是 `python` 3.14.10 的真实依赖（`Depends On: ... openssl-3 ...`），必须从 ignore 中移除
- [x] 已确认 `/etc/pacman.conf` 无 `IgnorePkg`，历史 ignore 来自手动命令行（`/var/log/pacman.log` 记录 74 个 `--ignore`）
- [ ] 用户审阅并确认本方案
- [ ] 确认后由我在本机修改脚本与 inventory（无需 root，仅编辑文件）

## 影响范围

| 对象 | 影响 |
|------|------|
| `scripts/pkg.sh` | 新增 `precheck` 子命令；`update` 前置调用；ignore 参数生成；保留原有 `--yes`/`--prune` 语义并补充新语义 |
| `inventory/local.yaml` | 新增 `packages.ignore`（68 项，去掉 `openssl-3` 与已删除的 7 项）和 `precheck` 配置段 |
| 系统包 | **仅当用户交互确认后**才删除；平时只读检查，不改系统 |
| `/var/log/pacman.log` / `ops-log` | 升级与删除操作按现有机制记录；实际删除额外写 `ops-log/YYYY-MM-DD_pkg-precheck-remove.md`（含回滚方案） |
| MySQL / Docker | 无影响，不动容器 |

## 实施步骤

### 1. inventory 新增 ignore 与预检配置（唯一真相源）

**文件**: `inventory/local.yaml`（在 `packages:` 段的 `aur:` 列表之后、`docker_apps:` 之前插入）

```yaml
  # 升级时忽略的包（唯一真相源；pkg.sh 读取后传给 pacman/yay）
  # 规则：被其它包真实依赖的包不要放这里（openssl-3 是 python 的依赖，禁止忽略）
  ignore:
    - aom
    - baidunetdisk-bin
    # ...（完整 68 项，见下方「ignore 初始清单」）
```

并新增顶层配置段：

```yaml
# --- 升级前预检配置 ---
precheck:
  enabled: true                       # pkg.sh update 是否自动跑预检
  report_all_stale: true              # 报告全部非仓库包（含 AUR 依赖），但仅统计
  cleanup_patterns:                   # 仅匹配这些模式的包才进入「删除候选」
    - "^lib32-"
  check_ignored_dependencies: true    # 检查 ignore 项是否被其它包依赖
  check_stale_ignore: true            # 检查 ignore 项是否已卸载/不在仓库
```

验证方法：

```bash
python3 -c "import yaml; d=yaml.safe_load(open('inventory/local.yaml')); print(len(d['packages']['ignore']), d['precheck'])"
# 预期：68 和上面的配置字典
```

### 2. `scripts/pkg.sh` 新增只读检测函数

**文件**: `scripts/pkg.sh`（插在 `get_declared_aur()` 之后）

新增函数（签名固定，供后续任务复用）：

| 函数 | 输出 | 说明 |
|------|------|------|
| `get_declared_ignore()` | 每行一个包名 | 读 `packages.ignore`；键不存在时输出空、返回 0 |
| `get_aur_closure()` | 每行一个包名（去重） | 已声明 AUR 包 + 其 `pactree -l` 前向依赖，版本号用 `sed -E 's/[<>=].*$//'` 剥离 |
| `find_stale_packages()` | `name<TAB>version` | 已安装包中，不在 `pacman -Slq` 且不在 AUR 闭包内者 |
| `check_ignored_dependencies()` | 文本行 | 对每个 ignore 项：未安装→失效提示；有反向依赖且依赖者不在 ignore→告警并列依赖者；非仓库且非 AUR→提示 |
| `build_ignore_args()` | 填充全局数组 `IGNORE_ARGS` | 每个 ignore 项转成两个元素 `--ignore <name>` |

实现要点：
- 现有 `yaml_list "packages.ignore" "$INVENTORY"` 可直接读取列表，无需改 `lib-yaml.sh`
- 所有管道命令加 `|| true`，避免 `set -euo pipefail` 下空结果误终止
- `pactree` 属 `pacman-contrib`，inventory 中已声明；缺失时降级为「仅用声明的 AUR 列表」并给出 warning
- 不使用 `IgnorePkg` 配置文件，全部走 inventory

验证方法：

```bash
bash -n scripts/pkg.sh
./scripts/pkg.sh precheck        # 任务 4 完成后可跑；此时仅验证函数不报错
```

### 3. `scripts/pkg.sh` 新增交互选择与删除

**文件**: `scripts/pkg.sh`（新增 `select_and_remove_stale()`）

流程：
1. 从 `find_stale_packages()` 结果中筛出匹配 `precheck.cleanup_patterns` 且不在 AUR 闭包内的包 → 删除候选
2. 打印候选清单（序号 / 包名 / 版本 / 反向依赖摘要）
3. 提示：`选择要删除的编号（逗号分隔，回车=全不选，a=全部）`
4. 对选中项先执行 `pacman -Rp <pkgs>` **干跑展示**（注意 `-n/--nosave` 与 `-p/--print` 互斥，不能用 `-Rnp`）
5. 再次确认 `[y/N]` 后执行 `sudo pacman -Rns <pkgs> --noconfirm`
6. 实际删除写 `ops-log/YYYY-MM-DD_pkg-precheck-remove.md`，含回滚方案（重装命令：`sudo pacman -S <pkgs>`；但这些包多已从仓库移除，回滚主要靠 `pacman -R` 前记录的版本清单 + 缓存/归档）

安全约束：
- 默认**全不选**（回车直接跳过），避免误操作
- `--yes/-y` **不授权删除**：跳过所有交互、只报告发现并继续升级，日志标注「预检发现未处理」
- 只有显式交互输入才触发删除；脚本自身不静默删除任何包
- root 命令由用户在自己的终端运行（本机无免密 sudo，agent 会话内无法执行）

验证方法：

```bash
./scripts/pkg.sh precheck          # 只报告，不出现删除提示
# 手动确认流程需要在终端交互，检查输出是否先打印干跑结果再提示确认
```

### 4. `scripts/pkg.sh` 新增 `precheck` 子命令 + `update` 前置调用

**文件**: `scripts/pkg.sh`

4a. `cmd_precheck()`：
- 依次调用 `find_stale_packages()`、`check_ignored_dependencies()`
- 分组输出：`[高危] lib32 遗留包（删除候选）` / `[参考] 其它非仓库包（多为 AUR，不删）` / `[ignore 校验]`
- 默认只报告；带 `--prune` 时调用 `select_and_remove_stale()`
- 设置 `LOG_SUMMARY="precheck: ${stale} stale, ${cand} candidates, ${ignore_warn} ignore warnings"`

4b. `cmd_update()` 开头插入：

```bash
if [[ "$(yaml_get 'precheck.enabled' "$INVENTORY" 2>/dev/null || echo false)" == "True" ]]; then
    cmd_precheck                      # 只读报告 +（非 --yes 时）交互选择删除
    [[ "$SKIP_CONFIRM" == "true" ]] && log_warn "预检发现未处理（--yes 不授权删除）"
fi
```

> 注：`yaml_get` 对 YAML 布尔值返回 `True`/`False`（Python `print` 结果），比较用 `True`。

4c. `build_ignore_args` 接入升级命令：

```bash
build_ignore_args
sudo pacman -Syu --noconfirm "${IGNORE_ARGS[@]}"
yay -Syu --noconfirm "${IGNORE_ARGS[@]}"
```

4d. `usage()` 增加 `precheck` 说明；参数解析 `case` 增加 `precheck) cmd_precheck ;;`。

验证方法：

```bash
./scripts/pkg.sh --help | grep precheck
./scripts/pkg.sh precheck                 # 输出三段报告，不删包
./scripts/pkg.sh update --yes             # 先看预检报告（不删），再正常升级
```

### 5. 文档与日志收尾

- 更新 `docs/local-ops-intro.pptx`（按 AGENTS.md 约定，结构/命令变更后运行 `/tmp/gen_pptx.py` 重新生成）
- 在 `docs/CHANGELOG.md` 记录新子命令
- 实际执行删除后再补 `ops-log/YYYY-MM-DD_pkg-precheck-remove.md`（本次方案确认与实现本身不删包，无需该日志）

## ignore 初始清单（68 项）

从 `/var/log/pacman.log` 最近一次命令的 74 个 `--ignore` 提取，去掉：
- `openssl-3` —— `python` 3.14.10 的真实依赖，忽略会导致 `cannot resolve "openssl-3"`
- `lib32-libspectre` `lib32-ghostscript` `lib32-tesseract` `lib32-libarchive` `lib32-libarchive-debug` `lib32-svt-av1` `lib32-svt-av1-debug` —— 已从系统删除

```yaml
    - aom
    - baidunetdisk-bin
    - brave-bin
    - cc-switch-bin
    - cursor-appimage
    - dav1d
    - deepseek-harness-bin
    - dingtalk-bin
    - electron22-bin
    - etcher-bin
    - extra-cmake-modules
    - gtkmm
    - kdoctools
    - kgamma
    - lib32-aalib
    - lib32-acl
    - lib32-aom
    - lib32-dav1d
    - lib32-giflib
    - lib32-gst-plugins-base
    - lib32-gst-plugins-base-libs
    - lib32-gstreamer
    - lib32-ijs
    - lib32-imlib2
    - lib32-jbig2dec
    - lib32-leptonica
    - lib32-libavif
    - lib32-libbpf
    - lib32-libcaca
    - lib32-libid3tag
    - lib32-libidn
    - lib32-libpaper
    - lib32-libraw
    - lib32-libsoup3
    - lib32-libtirpc
    - lib32-libvpx
    - lib32-libwebp
    - lib32-libxt
    - lib32-libyuv
    - lib32-lz4
    - lib32-openjpeg2
    - lib32-orc
    - lib32-pam
    - lib32-pcsclite
    - lib32-polkit
    - lib32-rav1e
    - lib32-taglib
    - lib32-v4l-utils
    - libarchive
    - libbpf
    - linuxqq-appimage
    - openai-codex-bin
    - openclaw
    - opencode-desktop-bin
    - openshot-bin
    - patchelf
    - pcsclite
    - pinokio-bin
    - plasma6-applets-panel-colorizer
    - python311
    - python-dbusmock
    - safeeyes
    - spotify
    - tabularis-bin
    - todesk-bin
    - w3m
    - xpipe-bin
    - ynote-desktop-bin
```

> 说明：清单中 AUR 包名（`*-bin`、`python311` 等）会传给 `yay`，仍按用户既有意图保留；预检会额外提示哪些 ignore 项已失效或已被卸载，便于后续逐步精简。

## 验证清单

- [ ] `bash -n scripts/pkg.sh` 通过；`shellcheck -S warning scripts/pkg.sh` 无新增 warning
- [ ] `python3` 解析 `inventory/local.yaml` 成功，`packages.ignore` 为 68 项且不含 `openssl-3`
- [ ] `./scripts/pkg.sh precheck` 输出三段报告，**不调用 sudo、不删除任何包**
- [ ] 报告中 57 个 lib32 候选被标为「删除候选」；声明的 AUR 包（`lib32-gst-plugins-base` 等）**不**出现在候选中
- [ ] ignore 校验能识别 `openssl-3` 类依赖冲突（可用临时测试项验证：`packages.ignore` 临时加入 `openssl-3`，报告应出现 `python` 依赖告警，随后移除）
- [ ] `./scripts/pkg.sh update --yes` 先跑预检报告、跳过删除、再执行升级
- [ ] 删除流程：先打印 `pacman -Rp` 干跑结果，再提示确认，回车不删
- [ ] 实际删除后 `ops-log/` 有对应记录与回滚方案

## 回滚方案

本方案实施阶段**只改两个文本文件**，不涉及系统包删除，回滚即还原文件：

```bash
# 1. 还原脚本与 inventory（实施前先备份）
cp scripts/pkg.sh scripts/pkg.sh.bak-precheck
cp inventory/local.yaml inventory/local.yaml.bak-precheck

# 回滚：
mv scripts/pkg.sh.bak-precheck scripts/pkg.sh
mv inventory/local.yaml.bak-precheck inventory/local.yaml
```

若用户后续通过预检删除了包并需要恢复：

```bash
# 仍在仓库的包可直接重装
sudo pacman -S <包名>

# 已从仓库移除的 lib32 包：从归档/缓存重装（如仍有旧包文件）
sudo pacman -U /path/to/<包名>-<版本>-<架构>.pkg.tar.zst
```

> 注意：这些 lib32 包多已从仓库移除，回滚难度高于删除本身——这正是保留确认清单与版本号记录的原因。

## 备注

### 关键设计决定

1. **不自动删**：即使 `pkg.sh update` 自动预检，也必须用户逐项确认；`--yes` 不授权删除。
2. **双入口**：`precheck` 独立只读；`update` 自动调用（可用 `precheck.enabled: false` 关闭）。
3. **AUR 误伤防护**：用「已声明 AUR 包 + `pactree -l` 依赖闭包」排除，避免把 141 个外来包全当垃圾。
4. **ignore 统一**：不再手写 `--ignore` 长命令；`pkg.sh` 从 inventory 读取并传给 pacman/yay，同时校验其有效性。
5. **openssl-3 禁令**：方案文档中明确写入注释，预检遇到被依赖的 ignore 项会告警。

### 已知边界

- `pactree -l` 依赖本地包数据库；若 DB 陈旧，AUR 闭包可能不全，候选清单可能偏多——因此默认不删、只报告。
- `pacman -Rp` 干跑只显示直接目标，`-Rns` 实际会连带删除不再需要的依赖；确认前展示的版本清单应作为回滚依据。
- 141 个外来包中仅 57 个 lib32 进入候选，其余按「参考」展示，避免误伤 AUR。
- 本机 agent 会话无免密 sudo；所有 root 命令需用户在自己的终端执行。

### 最新优化记录

- 无（本方案为新增功能，尚未实施）。
