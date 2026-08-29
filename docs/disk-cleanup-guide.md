# 磁盘清理指南

> **状态**: 已确认
> **创建日期**: 2026-07-17
> **适用范围**: Arch Linux / EndeavourOS 桌面系统

## 目录

1. [清理原则](#1-清理原则)
2. [诊断：空间去哪了](#2-诊断空间去哪了)
3. [Pacman 包缓存](#3-pacman-包缓存)
4. [孤立包](#4-孤立包)
5. [AUR 构建缓存](#5-aur-构建缓存)
6. [NPM / pnpm / pip 包管理器缓存](#6-npm--pnpm--pip-包管理器缓存)
7. [systemd journal 日志](#7-systemd-journal-日志)
8. [用户缓存目录](#8-用户缓存目录)
9. [KDE Baloo 文件索引](#9-kde-baloo-文件索引)
10. [旧内核](#10-旧内核)
11. [Docker 清理](#11-docker-清理)
12. [下载目录与用户内容](#12-下载目录与用户内容)
13. [一次性清理方案（全流程）](#13-一次性清理方案全流程)
14. [附录：各目录典型大小](#14-附录各目录典型大小)

---

## 1. 清理原则

### 核心原则

1. **缓存可删、数据不删** — 只清理可自动恢复的文件（包缓存、构建产物、日志、缩略图），不动个人文档、项目代码、数据库。
2. **先诊断、后操作、再验证** — 执行删除前确认大小，删除后验证空间释放。
3. **分层清理** — 按风险从低到高操作：用户缓存 → 包管理器缓存 → 系统日志 → 孤立包 → 旧内核。
4. **保留最近版本** — 包缓存保留最近 1-3 版，不全部清空（避免重装时全量重新下载）。
5. **避免 `rm -rf /` 类操作** — 路径确认后再执行。

### 安全红线

| 操作 | 风险等级 | 说明 |
|------|---------|------|
| 清理 `~/.cache` | 低 | 可自动重建 |
| 清理包缓存 | 低 | `pacman -Syu` 可恢复 |
| 压缩 journal | 低 | 日志自动轮转 |
| 删除孤立包 | 中 | 确认不再需要 |
| 删除旧内核 | 中 | 保留当前 + 前 1 个 |
| `rm -rf /var/cache/pacman/pkg` | 低 | 但优先用 paccache |
| `rm -rf ~` | **极高** | **绝对禁止** |

---

## 2. 诊断：空间去哪了

### 一键概览

```bash
# 磁盘整体使用
df -h /

# 各目录大小（从根开始逐层排查）
sudo du -sh /var/* /tmp /home/* 2>/dev/null | sort -rh | head -20

# 用户缓存
du -sh ~/.cache/* | sort -rh | head -20

# 查找超过 200MB 的大文件
sudo find / -xdev -type f -size +200M 2>/dev/null | sort -rh | head -20

# 已安装包数量 vs 缓存包数量
pacman -Q | wc -l        # 已安装
ls /var/cache/pacman/pkg/*.pkg.tar.zst | wc -l   # 缓存包数

# journal 日志占用
journalctl --disk-usage

# 孤立包列表
pacman -Qdtq
```

### 常用内置脚本

```bash
# local-ops 配套脚本
./scripts/storage/cleanup.sh status   # 概览
./scripts/storage/cleanup.sh dry-run  # 预览
./scripts/storage/cleanup.sh run      # 执行（交互确认）
./scripts/storage/disk.sh             # 磁盘使用详情
```

---

## 3. Pacman 包缓存

### 原理

Pacman 将每个下载的包保存在 `/var/cache/pacman/pkg/`。每次 `pacman -Syu` 或安装新包时，旧版本不会被自动删除，日积月累可达数 GB。

### 查看

```bash
du -sh /var/cache/pacman/pkg/
ls /var/cache/pacman/pkg/ | wc -l
```

### 清理

**保留最近 1 个版本（最激进）**：
```bash
sudo paccache -rk1
```

**保留最近 3 个版本（推荐）**：
```bash
sudo paccache -rk3
```

**删除已卸载包的缓存**：
```bash
sudo paccache -ruk0
```

**全部清空（不推荐，但可接受）**：
```bash
sudo rm -rf /var/cache/pacman/pkg/*
```

### 验证

```bash
du -sh /var/cache/pacman/pkg/   # 大小应显著下降
```

### 前置条件

```bash
sudo pacman -S pacman-contrib   # 提供 paccache 命令
```

### 附加：清理未下载完成的残包

```bash
sudo find /var/cache/pacman/pkg/ -name "*.part" -delete
```

### 自动化

```bash
# systemd 定时器（每周执行）
sudo systemctl enable paccache.timer --now
```

---

## 4. 孤立包

### 原理

孤立包是作为其他包依赖安装、但母包已被卸载后不再被任何包需要的包。这些包占用磁盘但无实际用途。

### 查看

```bash
# 列出所有孤立包
pacman -Qdtq

# 查看孤立包数量
pacman -Qdtq | wc -l

# 查看具体大小（需要 expac）
pacman -Qdtq | xargs -r pacman -Qi 2>/dev/null | grep -E "^(Name|Installed Size)"
```

### 清理

```bash
# 交互式确认删除
sudo pacman -Rns $(pacman -Qdtq)

# 直接删除（确认无误后）
sudo pacman -Rns $(pacman -Qdtq) --noconfirm
```

### 验证

```bash
pacman -Qdtq | wc -l   # 应为 0
```

### 注意事项

- 执行前查看孤立包列表，确认不包含你仍需要的包（如 `python`、`yarn` 等工具）。
- 常见无害孤立包：`linux-firmware`（如果手动安装过）、`*-debug` 调试符号包。

---

## 5. AUR 构建缓存

### 原理

`yay`（或 `paru`）在构建 AUR 包时，将下载的源码和编译产物缓存在 `~/.cache/yay/`。AUR 包体积大（如 `cursor-appimage`、`brave-bin`），缓存可能轻松超过 5GB。

### 查看

```bash
du -sh ~/.cache/yay
du -sh ~/.cache/yay/* | sort -rh | head -10
```

### 清理

```bash
# 方法一：yay 自带清理（仅清理未安装包的源码缓存）
yay -Sc --noconfirm

# 方法二：直接全部删除（推荐，缓存下次构建时会自动重新下载）
rm -rf ~/.cache/yay
```

### 验证

```bash
du -sh ~/.cache/yay/   # 应接近 0
```

### 注意事项

- `yay -Sc` 仅删除**已卸载** AUR 包的源码缓存。若所有 AUR 包仍在使用，可能几乎没有释放。
- `rm -rf ~/.cache/yay` 强制删除所有 AUR 构建文件（包括已安装包的缓存），下次 `yay -Syu` 时会重新下载构建。**无副作用**，仅需多等几秒构建时间。

---

## 6. NPM / pnpm / pip 包管理器缓存

### npm

```bash
# 查看
du -sh ~/.npm
du -sh ~/.npm/_npx   # npx 缓存（临时包）

# 清理全部
rm -rf ~/.npm

# 或使用自带命令
npm cache clean --force
```

### pnpm

```bash
# 查看存储路径
pnpm store path

# 查看状态（确认是否所有包仍在使用）
pnpm store status

# 清理未引用的包
pnpm store prune
```

### pip

```bash
# 查看
du -sh ~/.cache/pip

# 清理
rm -rf ~/.cache/pip

# 或
pip cache purge
```

### uv (Python 包管理器)

```bash
du -sh ~/.cache/uv
rm -rf ~/.cache/uv
```

### yarn

```bash
yarn cache clean
```

### pnpm 全局存储（若位于独立分区）

确认 pnpm store 路径是否在系统盘还是数据盘：
```bash
pnpm store path
# 若在 ${DATA_ROOT}/.pnpm-store/ 则不影响系统盘
```

---

## 7. systemd journal 日志

### 原理

systemd-journald 记录系统日志。默认无大小限制，长期运行可能占用数百 MB 至数 GB。

### 查看

```bash
journalctl --disk-usage
```

### 清理

```bash
# 压缩日志至指定大小上限（推荐 100M）
sudo journalctl --vacuum-size=100M

# 保留最近指定天数的日志
sudo journalctl --vacuum-time=7d
```

### 持久化配置（永久生效）

```bash
sudo sed -i 's/^#SystemMaxUse=/SystemMaxUse=100M/' /etc/systemd/journald.conf
sudo systemctl restart systemd-journald
```

### 验证

```bash
journalctl --disk-usage   # 应 ≤ 设定值
```

---

## 8. 用户缓存目录

### 原理

`~/.cache/` 下汇集了大量应用程序缓存，包括浏览器缓存、着色器编译缓存、桌面环境缩略图等。绝大多数可安全清理并在运行时自动重建。

### 可清理清单

| 目录 | 来源 | 典型大小 |
|------|------|---------|
| `~/.cache/yay` | AUR 构建 | ~7GB |
| `~/.cache/pip` | pip | ~400MB |
| `~/.cache/mesa_shader_cache*` | GPU 着色器 | ~200MB |
| `~/.cache/fontconfig` | 字体缓存 | ~20MB |
| `~/.cache/plasmashell` | KDE Plasma | ~20MB |
| `~/.cache/plasma_theme_*` | KDE 主题 | ~50MB |
| `~/.cache/systemsettings` | KDE 设置 | ~40MB |
| `~/.cache/calibre` | Calibre 电子书 | ~50MB |
| `~/.cache/cursor-updater` | Cursor IDE 更新 | ~150MB |
| `~/.cache/LarkShell` | 飞书 | ~80MB |
| `~/.cache/mozilla` | Firefox | ~200MB |
| `~/.cache/spotify` | Spotify | ~40MB |
| `~/.cache/uv` | uv | ~40MB |

### 清理

```bash
# 安全清理列表（自动重建，无副作用）
rm -rf ~/.cache/yay
rm -rf ~/.cache/pip
rm -rf ~/.cache/mesa_shader_cache*
rm -rf ~/.cache/fontconfig
rm -rf ~/.cache/plasmashell
rm -rf ~/.cache/plasma_theme_*
rm -rf ~/.cache/systemsettings
rm -rf ~/.cache/calibre
rm -rf ~/.cache/cursor-updater
rm -rf ~/.cache/LarkShell
rm -rf ~/.cache/uv

# 浏览器缓存（可能需要重新登录网站）
rm -rf ~/.cache/mozilla
rm -rf ~/.cache/google-chrome
rm -rf ~/.cache/chromium

# 一步到位（最激进，但安全）
rm -rf ~/.cache/*
```

### 验证

```bash
du -sh ~/.cache/   # 应远小于原来
```

---

## 9. KDE Baloo 文件索引

### 原理

Baloo 是 KDE Plasma 的文件搜索索引服务。它会索引全盘文件内容，索引数据库存储在 `~/.local/share/baloo/`。

### 查看

```bash
du -sh ~/.local/share/baloo
```

### 清理

```bash
# 停止并禁用索引服务（可选，如不常用文件搜索）
balooctl disable

# 删除已建立的索引
rm -rf ~/.local/share/baloo
```

### 重新启用

```bash
balooctl enable
```

---

## 10. 旧内核

### 原理

Arch Linux 每次内核更新会安装新版，旧内核保留在 `/boot/` 作为回退方案。长期未清理可能堆积多个旧内核。

### 查看

```bash
# 查看当前内核版本
uname -r

# 列出所有已安装内核包
pacman -Q linux linux-lts linux-zen 2>/dev/null

# 列出 /boot/ 中的内核文件
ls -lh /boot/vmlinuz*
```

### 清理

```bash
# 保留当前内核，删除旧版本
sudo pacman -R $(pacman -Qdtq | grep linux)   # 确认后再执行
```

> **Arch Linux 清理内核最佳实践**：
> 内核不属于孤立包体系。要删除旧内核，必须先安装 `linux-zen` 或 `linux-lts` 作为备用，再卸载旧版。
> 
> ```bash
> # 安装备用内核
> sudo pacman -S linux-zen
> # 重启进入备用内核后
> sudo pacman -R linux   # 删除旧内核
> ```
>
> 一般情况下，/boot 占用约 300MB，如果只有一个内核版本则无需处理。

---

## 11. Docker 清理

### 查看

```bash
# 一键概览
docker system df

# 详细查看各容器/镜像/卷
docker system df -v
```

### 清理

```bash
# 清理悬空镜像（无标签、未被引用的镜像层）
docker image prune -f

# 清理所有未使用的镜像、容器、网络（--volumes 可选）
docker system prune -f

# 清理包括卷在内的全部未使用资源（谨慎：会删除未被容器引用的卷）
docker system prune -af --volumes
```

### 验证

```bash
docker system df   # 确认 Reclaimable 为 0
```

---

## 12. 下载目录与用户内容

### 原则

- 只清理明显无用的文件（安装包、重复文件）
- 不替用户判断个人文件（照片、文档、视频）的去留

### 查看

```bash
du -sh ~/Downloads
du -sh ~/Downloads/* | sort -rh | head -20
```

### 清理类型

| 文件类型 | 判断标准 | 操作 |
|---------|---------|------|
| `.deb`、`.rpm` | 非 Arch 安装包，已无用 | `rm -f *.deb *.rpm` |
| `.pkg.tar.zst` | 已通过 pacman 安装 | `rm -f *.pkg.tar.zst` |
| `.AppImage` | 可能已解压使用 | 确认后删除 |
| `.exe`、`.msi` | Windows 安装包 | `rm -f *.exe *.msi` |
| `.zip`、`.tar.gz` | 已解压使用的 | `rm -f` |
| `.mp4` 视频 | 用户判断 | 询问后确定 |

### 示例

```bash
# 清理旧安装包
rm -f ~/Downloads/*.deb ~/Downloads/*.rpm
rm -f ~/Downloads/*.pkg.tar.zst
rm -f ~/Downloads/*.AppImage ~/Downloads/*.exe
rm -f ~/Downloads/*.zip ~/Downloads/*.tar.gz
```

### 其他用户目录

```bash
# ~/Documents 可能包含微信文件缓存
du -sh ~/Documents/xwechat_files
# 若确认无用可删除
rm -rf ~/Documents/xwechat_files

# ~/Videos 中可能有大视频文件
du -sh ~/Videos/* | sort -rh | head -10
```

### CXOffice / Wine 安装包缓存

```bash
# CrossOver 安装包缓存（均为已安装软件的原始安装包）
du -sh ~/.cxoffice/installers/

# 安全删除
rm -rf ~/.cxoffice/installers/*.exe ~/.cxoffice/installers/*.msi
```

---

## 13. 一次性清理方案（全流程）

以下是一个完整的、从安全到激进的阶梯式清理流程。建议按步骤逐级执行，每步后验证。

### 阶段 0：诊断

```bash
echo "=== 磁盘整体 ===" && df -h /
echo "=== 主要缓存 ==="
echo "Pacman:  $(du -sh /var/cache/pacman/pkg | awk '{print $1}')"
echo "Journal: $(journalctl --disk-usage | grep -oP '[\d.]+[KMG]')"
echo "用户缓存: $(du -sh ~/.cache | awk '{print $1}')"
echo "孤立包:   $(pacman -Qdtq | wc -l) 个"
yay -Sc --noconfirm 2>/dev/null
```

### 阶段 1：用户级清理（无需 sudo）

```bash
# ----- 包管理器缓存 -----
rm -rf ~/.cache/yay          # AUR 构建缓存
rm -rf ~/.npm ~/.npm/_npx    # npm 缓存
rm -rf ~/.cache/pip           # pip 缓存
rm -rf ~/.cache/uv            # uv 缓存

# ----- 应用缓存 -----
rm -rf ~/.cache/mesa_shader_cache*
rm -rf ~/.cache/cursor-updater
rm -rf ~/.cache/LarkShell
rm -rf ~/.cache/calibre
rm -rf ~/.cache/spotify/Browser/Cache

# ----- 桌面环境缓存 -----
rm -rf ~/.cache/fontconfig
rm -rf ~/.cache/plasmashell
rm -rf ~/.cache/plasma_theme_*
rm -rf ~/.cache/systemsettings
rm -rf ~/.cache/krunner
rm -rf ~/.cache/kio

# ----- KDE 索引 -----
balooctl disable 2>/dev/null
rm -rf ~/.local/share/baloo

# ----- 下载目录旧安装包 -----
rm -f ~/Downloads/*.deb ~/Downloads/*.rpm
rm -f ~/Downloads/*.pkg.tar.zst
rm -f ~/Downloads/*.AppImage

# ----- CrossOver 安装包 -----
rm -rf ~/.cxoffice/installers/*.exe ~/.cxoffice/installers/*.msi 2>/dev/null

# ----- pnpm 未引用包 -----
pnpm store prune 2>/dev/null

# 验证
df -h /
```

### 阶段 2：系统级清理（需要 sudo）

```bash
# ----- Pacman 缓存 -----
sudo paccache -rk1                    # 保留最新 1 个版本
sudo paccache -ruk0                   # 删除已卸载包的缓存

# ----- Journal 日志 -----
sudo journalctl --vacuum-size=100M    # 限制日志最大 100MB
# 或持久化配置
sudo sed -i 's/^#SystemMaxUse=/SystemMaxUse=100M/' /etc/systemd/journald.conf
sudo systemctl restart systemd-journald

# ----- 孤立包 -----
sudo pacman -Rns $(pacman -Qdtq) --noconfirm

# ----- Docker -----
docker system prune -f                # 清理悬空资源

# 验证
df -h /
```

### 阶段 3：深度排查

```bash
# 查找大文件
sudo find / -xdev -type f -size +500M -exec ls -lh {} \; 2>/dev/null

# 检查 /root 用户缓存
sudo du -sh /root/.cache

# 检查 /tmp 大文件
sudo find /tmp -type f -size +50M 2>/dev/null
```

---

## 14. 附录：各目录典型大小

| 目录 | 清理后典型大小 | 说明 |
|------|---------------|------|
| `/var/cache/pacman/pkg` | ~500MB - 1GB | 保留 1 个版本后 |
| `~/.cache/yay` | 0 | 清理后为 0 |
| `~/.cache` | ~200MB | 清理后为浏览器缓存 |
| `~/.npm` | 0 | 按需重新下载 |
| `~/.local/share/baloo` | 0 | 禁用后 |
| `/var/log/journal` | ~100M | 配置上限后 |
| `/boot` | ~300M | 单内核版本 |
| 合计可回收 | ~10-15GB | 首次清理典型值 |

### 参考：清理前后对比（本次实践）

```
清理前: /dev/sda2  98G  91G  2.7G   98% /
清理后: /dev/sda2  98G  80G   14G   87% /
释放:                                    ~11G
```

---

## 维护建议

### 定期清理频率

| 项目 | 建议频率 |
|------|---------|
| `yay -Sc` | 每月 |
| `paccache -rk1` | 每月或大版本更新后 |
| `journalctl --vacuum-size` | 每季度 |
| 孤立包清理 | 每季度 |
| `~/.npm` / `~/.cache/pip` | 每季度 |
| `balooctl disable; rm -rf ~/.local/share/baloo` | 一次性（确认不用文件搜索后） |

### local-ops 内置脚本

```bash
# 一键状态概览
./scripts/storage/cleanup.sh status

# 预览后执行
./scripts/storage/cleanup.sh dry-run
./scripts/storage/cleanup.sh run
```

### 注意事项

- **pacman 缓存不要保留 0 个版本** — 保留至少 1 个版本，方便回退或重装。
- **不要在系统运行关键任务时清理** — journal 压缩或孤立包删除可能短暂 I/O 高。
- **删除前 double-check** — 尤其是 `sudo rm -rf` 和 `find -delete` 类操作。
- **浏览器缓存删除后** — 部分网站需要重新登录，确保已保存密码。
- **pnpm store prune 无效时** — 如果所有包被引用，prune 不会释放空间；此时如果确信不需要，可直接 `rm -rf $(pnpm store path)`。
