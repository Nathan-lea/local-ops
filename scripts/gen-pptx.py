#!/usr/bin/env python3
"""Generate a PowerPoint presentation about the local-ops project."""

import os

from pptx import Presentation
from pptx.util import Inches, Pt, Emu
from pptx.dml.color import RGBColor
from pptx.enum.text import PP_ALIGN, MSO_ANCHOR
from pptx.enum.shapes import MSO_SHAPE

PRIMARY = RGBColor(0x1C, 0x28, 0x33)
SECONDARY = RGBColor(0x2E, 0x40, 0x53)
ACCENT = RGBColor(0x34, 0x98, 0xDB)
LIGHT = RGBColor(0xF4, 0xF6, 0xF6)
WHITE = RGBColor(0xFF, 0xFF, 0xFF)
DARK_TEXT = RGBColor(0x1C, 0x28, 0x33)
LIGHT_TEXT = RGBColor(0x7F, 0x8C, 0x9A)

SLIDE_WIDTH = Inches(13.333)
SLIDE_HEIGHT = Inches(7.5)

MARGIN_L = 0.8
MARGIN_R = 0.8
CONTENT_WIDTH = 13.333 - MARGIN_L - MARGIN_R


def set_slide_bg(slide, color):
    bg = slide.background
    fill = bg.fill
    fill.solid()
    fill.fore_color.rgb = color


def add_shape_with_fill(slide, left, top, width, height, color):
    shape = slide.shapes.add_shape(MSO_SHAPE.RECTANGLE, left, top, width, height)
    shape.fill.solid()
    shape.fill.fore_color.rgb = color
    shape.line.fill.background()
    return shape


def add_textbox(slide, left, top, width, height):
    return slide.shapes.add_textbox(left, top, width, height)


def set_paragraph(tf, text, size=18, color=DARK_TEXT, bold=False, alignment=PP_ALIGN.LEFT, font_name="Microsoft YaHei"):
    tf.word_wrap = True
    p = tf.paragraphs[0]
    p.text = text
    p.font.size = Pt(size)
    p.font.color.rgb = color
    p.font.bold = bold
    p.font.name = font_name
    p.alignment = alignment
    return p


def add_paragraph(tf, text, size=18, color=DARK_TEXT, bold=False, alignment=PP_ALIGN.LEFT, font_name="Microsoft YaHei", space_before=0, space_after=0):
    p = tf.add_paragraph()
    p.text = text
    p.font.size = Pt(size)
    p.font.color.rgb = color
    p.font.bold = bold
    p.font.name = font_name
    p.alignment = alignment
    if space_before:
        p.space_before = Pt(space_before)
    if space_after:
        p.space_after = Pt(space_after)
    return p


def add_bullet(tf, text, level=0, size=16, color=DARK_TEXT, bold=False):
    p = tf.add_paragraph()
    p.text = text
    p.font.size = Pt(size)
    p.font.color.rgb = color
    p.font.bold = bold
    p.font.name = "Microsoft YaHei"
    p.level = level
    return p


def add_accent_bar(slide, top, width=Inches(0.06)):
    bar = slide.shapes.add_shape(MSO_SHAPE.RECTANGLE, Inches(MARGIN_L), top, width, Inches(0.5))
    bar.fill.solid()
    bar.fill.fore_color.rgb = ACCENT
    bar.line.fill.background()
    return bar


def add_content_slide_title(slide, title_text):
    add_accent_bar(slide, Inches(0.5))
    tb = add_textbox(slide, Inches(MARGIN_L + 0.2), Inches(0.45), Inches(11), Inches(0.65))
    set_paragraph(tb.text_frame, title_text, size=30, color=PRIMARY, bold=True)
    # separator line
    line = slide.shapes.add_shape(MSO_SHAPE.RECTANGLE, Inches(MARGIN_L), Inches(1.15), Inches(CONTENT_WIDTH), Inches(0.02))
    line.fill.solid()
    line.fill.fore_color.rgb = ACCENT
    line.line.fill.background()


def make_content_slide(prs, title, callback):
    slide = prs.slides.add_slide(prs.slide_layouts[6])  # blank
    set_slide_bg(slide, WHITE)
    add_content_slide_title(slide, title)
    callback(slide)
    return slide


def make_table(slide, rows, cols, left, top, width, height):
    table_shape = slide.shapes.add_table(rows, cols, left, top, width, height)
    table = table_shape.table
    return table


def style_table_header(table, labels):
    for i, label in enumerate(labels):
        cell = table.cell(0, i)
        cell.text = label
        for p in cell.text_frame.paragraphs:
            p.font.size = Pt(15)
            p.font.bold = True
            p.font.color.rgb = WHITE
            p.font.name = "Microsoft YaHei"
            p.alignment = PP_ALIGN.CENTER
        cell.fill.solid()
        cell.fill.fore_color.rgb = SECONDARY
        cell.vertical_anchor = MSO_ANCHOR.MIDDLE


def style_table_cell(cell, text, size=14, bold=False, color=DARK_TEXT, align=PP_ALIGN.LEFT):
    cell.text = text
    for p in cell.text_frame.paragraphs:
        p.font.size = Pt(size)
        p.font.bold = bold
        p.font.color.rgb = color
        p.font.name = "Microsoft YaHei"
        p.alignment = align
    cell.vertical_anchor = MSO_ANCHOR.MIDDLE


def main():
    prs = Presentation()
    prs.slide_width = SLIDE_WIDTH
    prs.slide_height = SLIDE_HEIGHT

    # ── Slide 1: Title ──
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    set_slide_bg(slide, PRIMARY)

    # Decorative top bar
    add_shape_with_fill(slide, Inches(0), Inches(0), SLIDE_WIDTH, Inches(0.08), ACCENT)

    # Title
    tb = add_textbox(slide, Inches(1), Inches(2.0), Inches(11.333), Inches(1.2))
    set_paragraph(tb.text_frame, "local-ops", size=54, color=WHITE, bold=True, alignment=PP_ALIGN.LEFT)
    add_paragraph(tb.text_frame, "本地工作站运维工具箱", size=36, color=ACCENT, bold=False, alignment=PP_ALIGN.LEFT)

    # Subtitle
    tb2 = add_textbox(slide, Inches(1), Inches(3.6), Inches(11.333), Inches(0.8))
    set_paragraph(tb2.text_frame, "版本 1.0  |  声明式 · 模块化 · 安全", size=22, color=LIGHT_TEXT, alignment=PP_ALIGN.LEFT)

    # Bottom info bar
    add_shape_with_fill(slide, Inches(0), Inches(6.8), SLIDE_WIDTH, Inches(0.7), SECONDARY)
    tb3 = add_textbox(slide, Inches(1), Inches(6.85), Inches(11.333), Inches(0.5))
    set_paragraph(tb3.text_frame, "2026-05-27  |  纯 Bash 实现  |  单一真相源", size=16, color=LIGHT_TEXT, alignment=PP_ALIGN.LEFT)

    # ── Slide 2: Agenda ──
    def agenda_cb(slide):
        items = [
            ("01", "项目概述"),
            ("02", "架构设计"),
            ("03", "目录结构"),
            ("04", "核心命令"),
            ("05", "操作流程"),
            ("06", "设计原则"),
        ]
        for i, (num, label) in enumerate(items):
            y = 1.6 + i * 0.85
            # number circle
            circle = slide.shapes.add_shape(MSO_SHAPE.OVAL, Inches(MARGIN_L), Inches(y), Inches(0.5), Inches(0.5))
            circle.fill.solid()
            circle.fill.fore_color.rgb = ACCENT
            circle.line.fill.background()
            tf = circle.text_frame
            tf.word_wrap = False
            p = tf.paragraphs[0]
            p.text = num
            p.font.size = Pt(16)
            p.font.bold = True
            p.font.color.rgb = WHITE
            p.font.name = "Microsoft YaHei"
            p.alignment = PP_ALIGN.CENTER
            tf.paragraphs[0].space_before = Pt(0)
            tf.paragraphs[0].space_after = Pt(0)

            tb = add_textbox(slide, Inches(MARGIN_L + 0.8), Inches(y + 0.05), Inches(8), Inches(0.45))
            set_paragraph(tb.text_frame, label, size=22, color=DARK_TEXT, bold=False)

    make_content_slide(prs, "议程", agenda_cb)

    # ── Slide 3: 项目概述 ──
    def overview_cb(slide):
        tb = add_textbox(slide, Inches(MARGIN_L), Inches(1.5), Inches(CONTENT_WIDTH), Inches(1.0))
        set_paragraph(tb.text_frame,
            "local-ops 是一套本地工作站运维工具箱，通过声明式配置实现系统状态的自动化管理。",
            size=18, color=DARK_TEXT)
        add_paragraph(tb.text_frame,
            "核心原则：单一真相源 (Single Source of Truth)", size=18, color=DARK_TEXT,
            bold=True, space_before=16)

        items = [
            "语言：纯 Bash 实现，无 Node.js/Python 运行时依赖",
            "架构：inventory/local.yaml → 各脚本读取 → 同步系统状态",
            "范围：包管理 / Docker 应用 / 健康检查 / 安全扫描 / 存储 / 网络 / 系统 / 性能",
            "部署：systemd 定时器驱动自动化巡检",
        ]
        for item in items:
            add_bullet(tb.text_frame, f"  ▸  {item}", size=17, color=DARK_TEXT)

        # Highlight box
        box = add_shape_with_fill(slide, Inches(MARGIN_L), Inches(4.8), Inches(CONTENT_WIDTH), Inches(1.6), LIGHT)
        tb2 = add_textbox(slide, Inches(MARGIN_L + 0.3), Inches(4.9), Inches(CONTENT_WIDTH - 0.6), Inches(1.4))
        set_paragraph(tb2.text_frame, "核心工作流", size=20, color=ACCENT, bold=True)
        add_paragraph(tb2.text_frame,
            "编辑 inventory/local.yaml → 运行对应脚本 (pkg.sh / docker.sh / health.sh / security.sh) → 系统自动达到期望状态",
            size=16, color=DARK_TEXT)

    make_content_slide(prs, "项目概述", overview_cb)

    # ── Slide 4: 目录结构 ──
    def tree_cb(slide):
        tree_lines = [
            ("local-ops/", True, ACCENT),
            ("├── scripts/", True, SECONDARY),
            ("│   ├── core/", False, None),
            ("│   │   ├── pkg.sh", False, None),
            ("│   │   ├── docker.sh", False, None),
            ("│   │   ├── health.sh", False, None),
            ("│   │   └── security.sh", False, None),
            ("│   ├── lib/", False, None),
            ("│   │   ├── lib-yaml.sh", False, None),
            ("│   │   ├── lib-util.sh", False, None),
            ("│   │   └── lib-env.sh", False, None),
            ("│   ├── health/", False, None),
            ("│   │   ├── check-cpu", False, None),
            ("│   │   ├── check-disk", False, None),
            ("│   │   ├── check-mem", False, None),
            ("│   │   └── ...", False, None),
            ("│   ├── security/", False, None),
            ("│   │   ├── scan-firewall", False, None),
            ("│   │   ├── scan-docker", False, None),
            ("│   │   ├── aur-audit.sh", False, None),
            ("│   │   └── ...", False, None),
            ("│   ├── storage/", False, None),
            ("│   ├── network/", False, None),
            ("│   ├── system/", False, None),
            ("│   └── monitor/", False, None),
            ("├── inventory/  local.yaml", True, ACCENT),
            ("├── docker/     <name>/compose.yaml", False, None),
            ("├── systemd/    8 个 service + timer 单元", False, None),
            ("├── tests/      bats 测试框架", False, None),
            ("├── docs/       TEMPLATE.md + 审计报告", False, None),
            ("└── ops-log/    操作日志", False, None),
        ]
        tb = add_textbox(slide, Inches(MARGIN_L), Inches(1.5), Inches(CONTENT_WIDTH - 2), Inches(5.5))
        tf = tb.text_frame
        tf.word_wrap = True
        first = True
        for text, is_bold, color in tree_lines:
            if first:
                p = set_paragraph(tf, text, size=13, color=color or DARK_TEXT, bold=is_bold, font_name="Consolas")
                first = False
            else:
                p = add_paragraph(tf, text, size=13, color=color or DARK_TEXT, bold=is_bold, font_name="Consolas", space_before=1)
            p.space_after = Pt(1)

        # Right side annotation
        tb2 = add_textbox(slide, Inches(MARGIN_L + CONTENT_WIDTH - 3.5), Inches(1.5), Inches(3.3), Inches(5.0))
        tf2 = tb2.text_frame
        tf2.word_wrap = True
        set_paragraph(tf2, "设计要点", size=20, color=ACCENT, bold=True)
        notes = [
            "核心脚本统一入口",
            "共享库复用 (YAML/工具/环境)",
            "模块化健康检查 + 安全扫描",
            "单一真相源 (YAML)",
            "Docker Compose 应用管理",
            "systemd 定时自动化",
            "Bats 测试保障质量",
            "AUR 装前安全闸门（递归依赖）",
        ]
        for n in notes:
            add_bullet(tf2, f"  ▸  {n}", size=14, color=DARK_TEXT)
            tf2.paragraphs[-1].space_after = Pt(6)

    make_content_slide(prs, "目录结构", tree_cb)

    # ── Slide 5: 核心脚本一览 ──
    def scripts_cb(slide):
        scripts_data = [
            ("pkg.sh", "声明式包管理",
             ["bootstrap — 生成 inventory 包列表",
              "list / diff — 对比声明 vs 实际状态",
              "sync — 安装缺失包",
              "precheck — 升级前预检（只读/确认后删）",
              "update — 预检 + 全系统更新",
              "cache / orphans — 缓存和孤立包管理",
              "AUR 闸门 — 高风险包默认拦截"]),
            ("docker.sh", "Docker 应用管理",
             ["up / down — 启动 / 停止声明应用",
              "ps / status — 查看状态",
              "logs / renew / exec — 日志 / 更新 / 执行",
              "prune / top — 清理 / 资源排行"]),
            ("health.sh", "健康检查",
             ["CPU — 负载 / 温度 / 频率",
              "磁盘 — 使用率和 SMART",
              "内存 — 内存和交换空间",
              "Docker 状态检查",
              "孤立包和 pacnew 检查"]),
            ("security.sh", "安全扫描",
             ["防火墙状态检查",
              "端口监听检查",
              "Docker 端口暴露检查",
              "软件漏洞检查",
              "文件权限检查",
              "审计日志检查"]),
            ("aur-audit.sh", "AUR 安全审计",
             ["check — 单包审计（评分/规则/结论）",
              "scan — 已装 AUR 包体检",
              "gate — pkg.sh 装前闸门（递归依赖）",
              "--allow-aur-risk — 显式绕过（--yes 无效）"]),
        ]
        x_start = Inches(MARGIN_L)
        card_w = Inches((CONTENT_WIDTH - 0.8) / 5)
        for i, (name, desc, cmds) in enumerate(scripts_data):
            x = x_start + i * (card_w + Inches(0.2))
            y = Inches(1.5)

            # card background
            card = add_shape_with_fill(slide, x, y, card_w, Inches(5.2), LIGHT)

            # header
            hdr = add_shape_with_fill(slide, x, y, card_w, Inches(0.8), SECONDARY)
            tb = add_textbox(slide, x + Inches(0.1), y + Inches(0.05), card_w - Inches(0.2), Inches(0.7))
            set_paragraph(tb.text_frame, name, size=20, color=WHITE, bold=True, alignment=PP_ALIGN.CENTER)

            tb2 = add_textbox(slide, x + Inches(0.1), y + Inches(0.85), card_w - Inches(0.2), Inches(0.5))
            set_paragraph(tb2.text_frame, desc, size=12, color=ACCENT, bold=True, alignment=PP_ALIGN.CENTER)

            tb3 = add_textbox(slide, x + Inches(0.15), y + Inches(1.4), card_w - Inches(0.3), Inches(3.6))
            tf3 = tb3.text_frame
            tf3.word_wrap = True
            first = True
            for cmd in cmds:
                if first:
                    set_paragraph(tf3, cmd, size=11, color=DARK_TEXT)
                    first = False
                else:
                    add_paragraph(tf3, cmd, size=11, color=DARK_TEXT, space_before=6)

    make_content_slide(prs, "核心脚本一览", scripts_cb)

    # ── Slide 6: 快速参考表 ──
    def table_cb(slide):
        table = make_table(slide, 13, 2,
                           Inches(MARGIN_L), Inches(1.5),
                           Inches(CONTENT_WIDTH), Inches(4.8))
        table.columns[0].width = Inches(4)
        table.columns[1].width = Inches(CONTENT_WIDTH - 4)

        style_table_header(table, ["任务", "命令"])

        rows_data = [
            ("安装缺失包", "./scripts/pkg.sh sync"),
            ("预览变更", "./scripts/pkg.sh diff"),
            ("全系统更新（含预检）", "./scripts/pkg.sh update"),
            ("升级前预检", "./scripts/pkg.sh precheck"),
            ("AUR 单包审计", "./scripts/security/aur-audit.sh check <包名>"),
            ("已装 AUR 包体检", "./scripts/security/aur-audit.sh scan"),
            ("AUR 装前闸门", "./scripts/security/aur-audit.sh gate --out <TSV> <包名>..."),
            ("显式绕过 AUR 风险", "./scripts/pkg.sh sync --allow-aur-risk"),
            ("启动应用", "./scripts/docker-apps.sh up"),
            ("应用状态", "./scripts/docker-apps.sh ps"),
            ("健康检查", "./scripts/health-check.sh"),
            ("安全扫描", "./scripts/security-scan.sh"),
        ]
        for i, (task, cmd) in enumerate(rows_data):
            style_table_cell(table.cell(i + 1, 0), task, size=16, bold=True)
            cell = table.cell(i + 1, 1)
            style_table_cell(cell, cmd, size=15, color=ACCENT)
            cell.fill.solid()
            cell.fill.fore_color.rgb = LIGHT
            table.cell(i + 1, 0).fill.solid()
            table.cell(i + 1, 0).fill.fore_color.rgb = LIGHT

    make_content_slide(prs, "快速参考", table_cb)

    # ── Slide 7: 操作流程 ──
    def workflow_cb(slide):
        steps = [
            ("01  设计方案", "写入 docs/<software>-setup.md\n使用 docs/TEMPLATE.md 模板"),
            ("02  等待确认", '用户审阅方案，回复"可以执行"'),
            ("03  按方案执行", "严格按方案步骤操作\n不跳过、不偏离"),
            ("04  记录日志", "写入 ops-log/<date>_<action>.md\n引用方案文件，附回滚方案"),
        ]
        step_w = Inches((CONTENT_WIDTH - 0.9) / 4)
        for i, (title, desc) in enumerate(steps):
            x = Inches(MARGIN_L) + i * (step_w + Inches(0.3))
            y = Inches(1.6)

            # Step number circle
            circle = slide.shapes.add_shape(MSO_SHAPE.OVAL, x + step_w / 2 - Inches(0.35), Inches(y), Inches(0.7), Inches(0.7))
            circle.fill.solid()
            circle.fill.fore_color.rgb = ACCENT
            circle.line.fill.background()
            tf = circle.text_frame
            p = tf.paragraphs[0]
            p.text = str(i + 1)
            p.font.size = Pt(24)
            p.font.bold = True
            p.font.color.rgb = WHITE
            p.font.name = "Microsoft YaHei"
            p.alignment = PP_ALIGN.CENTER

            # Arrow between steps
            if i < 3:
                ax = x + step_w + Inches(0.05)
                arrow = add_textbox(slide, ax, y + Inches(0.15), Inches(0.3), Inches(0.4))
                set_paragraph(arrow.text_frame, "→", size=28, color=ACCENT, bold=True, alignment=PP_ALIGN.CENTER)

            # Title
            tb = add_textbox(slide, x, y + Inches(1.0), step_w, Inches(0.5))
            set_paragraph(tb.text_frame, title, size=18, color=SECONDARY, bold=True, alignment=PP_ALIGN.CENTER)

            # Description
            tb2 = add_textbox(slide, x, y + Inches(1.5), step_w, Inches(2.0))
            tf2 = tb2.text_frame
            tf2.word_wrap = True
            set_paragraph(tf2, desc, size=14, color=DARK_TEXT, alignment=PP_ALIGN.CENTER)

        # Bottom note
        box = add_shape_with_fill(slide, Inches(MARGIN_L), Inches(5.4), Inches(CONTENT_WIDTH), Inches(0.8), LIGHT)
        tb = add_textbox(slide, Inches(MARGIN_L + 0.2), Inches(5.5), Inches(CONTENT_WIDTH - 0.4), Inches(0.6))
        set_paragraph(tb.text_frame,
            "例外：日常运维命令（pkg.sh sync/diff、docker-apps.sh up/ps/logs、健康检查、安全扫描）无需方案，直接执行",
            size=14, color=DARK_TEXT, alignment=PP_ALIGN.CENTER)

    make_content_slide(prs, "操作流程", workflow_cb)

    # ── Slide 8: 架构图解 ──
    def arch_cb(slide):
        # This slide uses a text-based architecture description
        # Top: inventory
        box_w = Inches(4)
        box_h = Inches(0.7)

        # inventory box
        inv = add_shape_with_fill(slide, Inches(SLIDE_WIDTH / 2 - box_w / 2), Inches(1.5), box_w, box_h, SECONDARY)
        tb = add_textbox(slide, Inches(SLIDE_WIDTH / 2 - box_w / 2), Inches(1.55), box_w, box_h - Inches(0.1))
        set_paragraph(tb.text_frame, "inventory / local.yaml", size=20, color=WHITE, bold=True, alignment=PP_ALIGN.CENTER)

        # Arrows down label
        tb_arrow = add_textbox(slide, Inches(SLIDE_WIDTH / 2 - 1), Inches(2.25), Inches(2), Inches(0.4))
        set_paragraph(tb_arrow.text_frame, "▼  ▼  ▼  ▼", size=18, color=ACCENT, alignment=PP_ALIGN.CENTER)

        # 4 script boxes
        scripts = ["pkg.sh", "docker.sh", "health.sh", "security.sh"]
        sbox_w = Inches(2.5)
        sbox_h = Inches(0.65)
        total_w = len(scripts) * (sbox_w + Inches(0.3)) - Inches(0.3)
        start_x = Inches(SLIDE_WIDTH / 2 - total_w / 2)
        for i, name in enumerate(scripts):
            x = start_x + i * (sbox_w + Inches(0.3))
            y = Inches(2.7)
            sbox = add_shape_with_fill(slide, x, y, sbox_w, sbox_h, ACCENT)
            tb = add_textbox(slide, x, y + Inches(0.05), sbox_w, sbox_h - Inches(0.1))
            set_paragraph(tb.text_frame, name, size=18, color=WHITE, bold=True, alignment=PP_ALIGN.CENTER)

            # line down
            line = slide.shapes.add_shape(MSO_SHAPE.RECTANGLE, x + sbox_w / 2 - Inches(0.015), y + sbox_h, Inches(0.03), Inches(0.4))
            line.fill.solid()
            line.fill.fore_color.rgb = ACCENT
            line.line.fill.background()

        # lib modules row
        libs = ["lib-yaml.sh", "lib-util.sh", "lib-env.sh"]
        lbox_w = Inches(2.0)
        total_lw = len(libs) * (lbox_w + Inches(0.2)) - Inches(0.2)
        lstart_x = Inches(SLIDE_WIDTH / 2 - total_lw / 2)
        ly = Inches(3.85)
        for i, name in enumerate(libs):
            x = lstart_x + i * (lbox_w + Inches(0.2))
            lbox = add_shape_with_fill(slide, x, ly, lbox_w, Inches(0.55), LIGHT)
            tb = add_textbox(slide, x, ly + Inches(0.05), lbox_w, Inches(0.45))
            set_paragraph(tb.text_frame, name, size=13, color=SECONDARY, bold=True, alignment=PP_ALIGN.CENTER)

        # Labels for sub-modules
        subs = [
            ("health/", ["check-cpu", "check-disk", "check-mem", "check-docker"], Inches(2.3)),
            ("security/", ["scan-firewall", "scan-docker", "scan-audit"], Inches(7.3)),
        ]
        for label, items, x_start in subs:
            y = Inches(4.8)
            tb = add_textbox(slide, x_start, y, Inches(2.5), Inches(0.4))
            set_paragraph(tb.text_frame, label, size=15, color=ACCENT, bold=True)
            for j, item in enumerate(items):
                tb2 = add_textbox(slide, x_start + Inches(0.2), y + Inches(0.4) + j * Inches(0.35), Inches(3.5), Inches(0.35))
                set_paragraph(tb2.text_frame, f"  ▸  {item}", size=12, color=DARK_TEXT)

        # Bottom annotation
        box = add_shape_with_fill(slide, Inches(MARGIN_L), Inches(6.1), Inches(CONTENT_WIDTH), Inches(0.8), LIGHT)
        tb = add_textbox(slide, Inches(MARGIN_L + 0.2), Inches(6.15), Inches(CONTENT_WIDTH - 0.4), Inches(0.7))
        set_paragraph(tb.text_frame,
            "所有脚本通过 source 引入 lib 库  |  各脚本读取 inventory/local.yaml 获取期望状态  |  systemd 定时器触发自动化巡检",
            size=13, color=DARK_TEXT, alignment=PP_ALIGN.CENTER)

    make_content_slide(prs, "架构图解", arch_cb)

    # ── Slide 9: 设计原则 ──
    def principles_cb(slide):
        principles = [
            ("单一真相源", "inventory/local.yaml 是系统和应用的唯一期望状态定义",
             "▸  所有脚本从此文件读取配置"),
            ("声明式配置", "编辑 inventory，运行脚本，系统自动达到期望状态",
             "▸  无需手动干预，可重复、可审计"),
            ("纯 Bash 实现", "无 Node.js / Python 运行时依赖",
             "▸  仅需 Bash 4.4+ 和常见 GNU 工具"),
            ("模块化架构", "核心 + 子模块，按功能分组",
             "▸  共享库复用，新增功能不影响现有模块"),
            ("systemd 定时器", "健康检查每小时第 37 分钟运行",
             "▸  安全扫描每天 03:17 运行"),
            ("安全第一", "sudo 权限分离，AUR 通过 yay 安装",
             "▸  所有破坏性变更记录到 ops-log，附回滚方案"),
        ]
        pbox_w = Inches((CONTENT_WIDTH - 0.4) / 2)
        for i, (title, desc, detail) in enumerate(principles):
            col = i % 2
            row = i // 2
            x = Inches(MARGIN_L) + col * (pbox_w + Inches(0.4))
            y = Inches(1.5) + row * Inches(1.7)

            box = add_shape_with_fill(slide, x, y, pbox_w, Inches(1.5), LIGHT)
            # accent left border
            border = add_shape_with_fill(slide, x, y, Inches(0.06), Inches(1.5), ACCENT)

            tb = add_textbox(slide, x + Inches(0.2), y + Inches(0.1), pbox_w - Inches(0.3), Inches(0.45))
            set_paragraph(tb.text_frame, title, size=20, color=SECONDARY, bold=True)

            tb2 = add_textbox(slide, x + Inches(0.2), y + Inches(0.55), pbox_w - Inches(0.3), Inches(0.4))
            set_paragraph(tb2.text_frame, desc, size=13, color=DARK_TEXT)

            tb3 = add_textbox(slide, x + Inches(0.2), y + Inches(0.95), pbox_w - Inches(0.3), Inches(0.4))
            set_paragraph(tb3.text_frame, detail, size=12, color=ACCENT)

    make_content_slide(prs, "设计原则", principles_cb)

    # ── Slide 10: Thank You ──
    slide = prs.slides.add_slide(prs.slide_layouts[6])
    set_slide_bg(slide, PRIMARY)
    add_shape_with_fill(slide, Inches(0), Inches(0), SLIDE_WIDTH, Inches(0.08), ACCENT)

    tb = add_textbox(slide, Inches(1), Inches(2.5), Inches(11.333), Inches(1.2))
    set_paragraph(tb.text_frame, "Thank You", size=54, color=WHITE, bold=True, alignment=PP_ALIGN.CENTER)
    add_paragraph(tb.text_frame, "感谢您的关注", size=36, color=ACCENT, bold=False, alignment=PP_ALIGN.CENTER)

    tb2 = add_textbox(slide, Inches(1), Inches(4.2), Inches(11.333), Inches(0.8))
    set_paragraph(tb2.text_frame, "github.com/anomalyco/local-ops", size=22, color=LIGHT_TEXT, alignment=PP_ALIGN.CENTER)

    add_shape_with_fill(slide, Inches(0), Inches(6.8), SLIDE_WIDTH, Inches(0.7), SECONDARY)
    tb3 = add_textbox(slide, Inches(1), Inches(6.85), Inches(11.333), Inches(0.5))
    set_paragraph(tb3.text_frame, "声明式 · 模块化 · 安全  |  让运维变得简单", size=16, color=LIGHT_TEXT, alignment=PP_ALIGN.CENTER)

    # Save
    output_path = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                               "docs", "local-ops-intro.pptx")
    prs.save(output_path)
    print(f"Presentation saved to {output_path}")


if __name__ == "__main__":
    main()
