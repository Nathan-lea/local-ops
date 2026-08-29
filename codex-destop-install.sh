#!/usr/bin/env bash
  #  EndevourOS / Arch Linux – One‑click Codex Desktop installer
  #  ---------------------------------------------------------
  #  What the script does:
  #   1️⃣ 安装运行时依赖 (node、git、Electron 需要的系统库)
  #   2️⃣ 下载 GitHub 上最新的 Linux‑x64 tar.gz 包
  #   3️⃣ 解压到 /opt/codex-desktop
  #   4️⃣ 为系统菜单创建 .desktop 条目
  #   5️⃣ 在 ~/.local/bin 放置软链接，方便在终端直接执行
  #  ---------------------------------------------------------
  #  Run with:
  #      chmod +x install-codex-desktop.sh
  #      ./install-codex-desktop.sh
  #  ---------------------------------------------------------

  set -euo pipefail

  # ---------- 1. 依赖 -------------------------------------------------
  # 基础工具
  if ! command -v curl >/dev/null; then
    echo "安装 curl ..."
    sudo pacman -Sy --needed --noconfirm curl
  fi
  if ! command -v jq >/dev/null; then
    echo "安装 jq (用于解析 GitHub API) ..."
    sudo pacman -Sy --needed --noconfirm jq
  fi

  # Node.js + npm（Codex Desktop 并不强制使用 Node，但我们把它当作运行时工具）
  echo "安装 nodejs、npm、git 以及 Electron 必备系统库 ..."
  sudo pacman -Sy --needed --noconfirm \
    nodejs npm git \
    libnss libxss gtk3 at-spi2-core \
    alsa-lib libgbm libxkbcommon \
    mesa libdrm xprop libxrandr

  # ---------- 2. 获取最新 Release ------------------------------------
  TMPDIR=$(mktemp -d)
  cd "$TMPDIR"

  echo "查询 GitHub 上最新的 Codex Desktop 发行版 ..."
  RELEASE_URL=$(curl -s https://api.github.com/repos/codex-team/codex-desktop/releases/latest \
    | jq -r '.assets[] | select(.name|test("linux-x64.tar.gz$")) | .browser_download_url')

  if [[ -z "$RELEASE_URL" ]]; then
    echo "❌ 未找到 Linux‑x64 发行包，请检查网络或仓库是否改名"
    exit 1
  fi

  echo "下载 ${RELEASE_URL##*/} ..."
  curl -L -O "$RELEASE_URL"

  # ---------- 3. 解压并放到系统目录 ----------------------------------
  ARCHIVE=$(ls *.tar.gz)
  echo "解压 $ARCHIVE ..."
  tar -xzf "$ARCHIVE"

  # 解压后通常会得到一个目录，比如 codex-desktop-linux-x64
  EXTRACTED_DIR=$(find . -maxdepth 1 -type d -name "codex-desktop-linux-*" | head -n1)
  if [[ -z "$EXTRACTED_DIR" ]]; then
    echo "❌ 未找到解压后的目录"
    exit 1
  fi

  echo "将 $EXTRACTED_DIR 安装到 /opt/codex-desktop (需要 sudo) ..."
  sudo rm -rf /opt/codex-desktop
  sudo mv "$EXTRACTED_DIR" /opt/codex-desktop

  # ---------- 4. 创建桌面快捷方式 ------------------------------------
  DESKTOP_FILE="/usr/share/applications/codex-desktop.desktop"
  echo "创建桌面条目 $DESKTOP_FILE ..."
  sudo tee "$DESKTOP_FILE" > /dev/null <<'EOF'
[Desktop Entry]
Name=Codex Desktop
Comment=AI coding assistant (Electron)
Exec=/opt/codex-desktop/codex-desktop
Icon=/opt/codex-desktop/resources/app/icon.png
Terminal=false
Type=Application
Categories=Development;
EOF

  # 给图标文件设置合适权限（确保桌面环境能读取）
  sudo chmod +r /opt/codex-desktop/resources/app/icon.png

  # ---------- 5. 为终端提供快捷命令 ----------------------------------
  BIN_LINK="$HOME/.local/bin/codex-desktop"
  mkdir -p "$(dirname "$BIN_LINK")"
  echo "在 $BIN_LINK 创建软链接 ..."
  ln -sf /opt/codex-desktop/codex-desktop "$BIN_LINK"

  # ---------- 收尾 ----------------------------------------------------
  echo
  echo "✅ Codex Desktop 安装完成！"
  echo "  - 在桌面环境的应用菜单里可以找到 \"Codex Desktop\""
  echo "  - 终端中直接运行:  codex-desktop"
  echo
  echo "首次运行会弹出登录页面，按提示登录即可使用。"
  echo
  echo "若想更新到新版本，只需要再次运行本脚本（它会自动替换 /opt/codex-desktop）。"

  # 清理临时目录
  cd /
  rm -rf "$TMPDIR"

