#!/usr/bin/env python3
"""AUR PKGBUILD 静态风险分析器。

只把 PKGBUILD 当文本读取，绝不 source / eval / 执行其中任何命令。
规则与分值来自 docs/aur-audit-setup.md；stdout 输出单个 JSON 对象。
退出码：2 = CLI 用法错误，0 = 分析完成（与 verdict 无关）。
"""
from __future__ import annotations

import argparse
import json
import re
import sys
import time
from pathlib import Path
from urllib.parse import urlparse

MAX_EVIDENCE = 120
CRITICAL_RULES = frozenset({"P1", "P9"})
RULE_SCORES = {
    "M1": 15,
    "M2": 20,
    "M3": 10,
    "M4": 10,
    "P1": 30,
    "P2": 20,
    "P3": 25,
    "P4": 25,
    "P5": 15,
    "P6": 15,
    "P7": 20,
    "P8": 20,
    "P9": 30,
}
META_KEYS = ("NumVotes", "OutOfDate", "Maintainer", "Popularity", "LastModified", "Name", "Version")
YEAR_SECONDS = 365 * 24 * 60 * 60


def read_text(path: str) -> str:
    """读取文本文件；路径缺失或不可读时返回空串，不抛异常。"""
    if not path:
        return ""
    try:
        return Path(path).read_text(encoding="utf-8", errors="replace")
    except (OSError, ValueError):
        return ""


def assignment(text: str, key: str) -> str | None:
    match = re.search(rf"^\s*{re.escape(key)}\s*=\s*(.+?)\s*$", text, re.M)
    return match.group(1) if match else None


def scalar_assignment(text: str, key: str) -> str | None:
    raw = assignment(text, key)
    if raw is None:
        return None
    return raw.strip().strip("'\"()").strip("'\"") or None


def source_urls(text: str) -> list[str]:
    block = re.search(r"^\s*source\s*=\s*\((.*?)\)", text, re.M | re.S)
    chunk = block.group(1) if block else (assignment(text, "source") or "")
    return re.findall(r"(?:git\+)?https?://[^\s'\"()]+", chunk)


def meta_value(meta: dict, *names: str, default=None):
    for name in names:
        if name in meta and meta[name] not in (None, ""):
            return meta[name]
    return default


def as_number(value) -> float | None:
    if isinstance(value, bool):
        return None
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def truthy(value) -> bool:
    if value is None:
        return False
    if isinstance(value, str):
        return value.strip().lower() not in ("", "0", "false", "null", "none", "no")
    return bool(value)


def meta_fragment(raw_meta: str, *keys: str) -> str:
    """从 --meta 原文截取命中的 JSON 键值片段，不重写其内容。"""
    value_pattern = (
        r'(?:-?\d+(?:\.\d+)?(?:[eE][+-]?\d+)?|true|false|null'
        r'|"(?:\\.|[^"\\])*"|\[[^\]]*\]|\{[^{}]*\})'
    )
    for key in keys:
        match = re.search(r'"' + re.escape(key) + r'"\s*:\s*' + value_pattern, raw_meta)
        if match:
            return match.group(0)
    return ""


def meta_span(raw_meta: str, *fragments: str) -> str:
    """截取覆盖多个命中片段的最小原文区间。"""
    spans = []
    for fragment in fragments:
        start = raw_meta.find(fragment) if fragment else -1
        if start >= 0:
            spans.append((start, start + len(fragment)))
    if not spans:
        return ""
    return raw_meta[min(start for start, _ in spans):max(end for _, end in spans)]


# makepkg 支持的校验和数组都算有效校验；索引赋值（如 sha512sums[0]=...）也算。
CHECKSUM_ARRAY_RE = (
    r"^\s*(?:md5|sha1|sha224|sha256|sha384|sha512|b2)"
    r"sums(?:\[\d+\])?\s*=\s*(\(.*?\)|[^\n#]*)"
)


def checksum_tokens(text: str) -> list[str]:
    """取所有 makepkg 校验和数组的值；括号、空白与注释都不算校验和。"""
    tokens: list[str] = []
    for match in re.finditer(CHECKSUM_ARRAY_RE, text, re.M | re.S):
        value = match.group(1)
        chunk = value[1:-1] if value.startswith("(") else value
        tokens.extend(re.findall(r"['\"]([^'\"]+)['\"]", chunk))
        # 去掉引号片段与行尾注释后，剩余的词才是未加引号的校验和
        bare = re.sub(r"['\"][^'\"]*['\"]", " ", chunk).split("#", 1)[0]
        tokens.extend(bare.split())
    return tokens


class Findings:
    """每条规则最多一条 finding；evidence 保留命中原文并截断。"""

    def __init__(self) -> None:
        self.items: list[dict] = []
        self._seen: set[str] = set()

    def add(self, rule_id: str, message: str, evidence) -> None:
        if rule_id in self._seen:
            return
        self._seen.add(rule_id)
        snippet = str(evidence).strip()[:MAX_EVIDENCE] or rule_id
        self.items.append({
            "id": rule_id,
            "severity": "critical" if rule_id in CRITICAL_RULES else "warning",
            "message": message,
            "evidence": snippet,
        })


def check_metadata(meta: dict, findings: Findings, raw_meta: str) -> None:
    if not meta:
        return

    ood = meta_value(meta, "OutOfDate", "out_of_date")
    if truthy(ood):
        findings.add("M1", "AUR 包被标记 out-of-date",
                     meta_fragment(raw_meta, "OutOfDate", "out_of_date"))

    maintainer = meta_value(meta, "Maintainer", "maintainer")
    if maintainer is None:
        findings.add("M2", "维护者缺失（orphan）", "Maintainer=<missing>")
    elif str(maintainer).strip().lower() in ("orphan", "none", "null", "-"):
        findings.add("M2", "维护者缺失（orphan）",
                     meta_fragment(raw_meta, "Maintainer", "maintainer"))

    votes = as_number(meta_value(meta, "NumVotes", "votes"))
    popularity = as_number(meta_value(meta, "Popularity", "popularity"))
    if votes is not None and popularity is not None and votes < 2 and popularity < 0.1:
        findings.add(
            "M3", "票数 <2 且流行度 <0.1",
            meta_span(
                raw_meta,
                meta_fragment(raw_meta, "NumVotes", "votes"),
                meta_fragment(raw_meta, "Popularity", "popularity"),
            ),
        )

    last_modified = as_number(meta_value(meta, "LastModified", "last_modified"))
    if last_modified is not None and time.time() - last_modified > YEAR_SECONDS:
        findings.add("M4", "超过 365 天未更新",
                     meta_fragment(raw_meta, "LastModified", "last_modified"))


def check_pkgbuild(text: str, pkgname: str, trusted_csv: str, findings: Findings) -> None:
    sources = source_urls(text)
    is_vcs = pkgname.endswith("-git") or any(src.startswith("git+") for src in sources)

    for src in sources:
        if src.startswith("git+") and "rev=" not in src:
            findings.add("P5", "VCS 来源未固定 commit（缺少 ?rev=）", src)

    trusted_hosts = {d.strip().lower().lstrip(".") for d in trusted_csv.split(",") if d.strip()}
    for src in sources:
        raw = src[4:] if src.startswith("git+") else src
        host = (urlparse(raw).hostname or "").lower()
        if host and not any(host == d or host.endswith("." + d) for d in trusted_hosts):
            findings.add("P6", f"来源域名 {host} 不在可信域名列表", src)

    sum_tokens = checksum_tokens(text)
    has_real_sum = any(token.upper() != "SKIP" for token in sum_tokens)
    has_skip_sum = any(token.upper() == "SKIP" for token in sum_tokens)
    remote_sources = [src for src in sources if re.match(r"^(?:git\+)?https?://", src)]
    if remote_sources and not has_real_sum and not (is_vcs and has_skip_sum):
        findings.add("P7", "远程来源缺少有效校验和", remote_sources[0])

    for line in text.splitlines():
        if not line.strip():
            continue
        if re.search(r"\b(?:curl|wget)\b[^|]*\|\s*(?:sudo\s+)?(?:ba)?sh\b", line, re.I):
            findings.add("P1", "远程脚本通过管道直接执行", line)
        if re.search(r"\b(?:sudo|doas|pkexec)\b|\bsu\s+-", line, re.I):
            findings.add("P2", "PKGBUILD 含提权命令", line)
        rm_match = re.search(r"\brm\s+-[A-Za-z]*[rR][A-Za-z]*\s+([^\s;&|]+)", line, re.I)
        if rm_match:
            target = rm_match.group(1).strip("'\"")
            if target.startswith(("/", "$HOME", "~")) or ".." in target:
                findings.add("P3", "rm -rf 指向绝对路径或 $HOME 之外", line)
        if (re.search(r"\bchmod\b[^\n]*\b[2467][0-7]{3}\b", line, re.I)
                or re.search(r"\bchmod\b[^\n]*\bu\+s\b", line, re.I)
                or re.search(r"\bchown\b[^\n]*\broot\b", line, re.I)):
            findings.add("P4", "设置 SUID/SGID 或 root 属主", line)
        if re.search(
            r"\b(?:bash|sh|zsh|python3?|node|perl|ruby|php)\s+[\w./$~-]+?\.(?:sh|cjs|js|py|pl|rb|php)\b",
            line,
            re.I,
        ):
            findings.add("P8", "构建期执行外部脚本", line)
        if re.search(r"\beval\b", line, re.I) or re.search(r"\bbase64\b.*(?:-d\b|--decode|-D\b)", line, re.I):
            findings.add("P9", "混淆手法：eval 或 base64 解码执行", line)


def resolve_version(pkg_text: str, srcinfo_text: str, meta: dict) -> str:
    pkgver = scalar_assignment(srcinfo_text, "pkgver") or scalar_assignment(pkg_text, "pkgver")
    pkgrel = scalar_assignment(srcinfo_text, "pkgrel") or scalar_assignment(pkg_text, "pkgrel")
    if pkgver:
        return f"{pkgver}-{pkgrel}" if pkgrel else pkgver
    return str(meta_value(meta, "Version", "version", default="") or "")


def analyze(pkgbuild: str, srcinfo: str, meta: dict, raw_meta: str,
            trusted_csv: str, block_score: int) -> dict:
    pkg_text = read_text(pkgbuild)
    srcinfo_text = read_text(srcinfo)

    pkgname = scalar_assignment(pkg_text, "pkgname") or str(
        meta_value(meta, "Name", "pkgname", default="") or ""
    )
    version = resolve_version(pkg_text, srcinfo_text, meta)
    metadata_status = "available" if any(key in meta for key in META_KEYS) else "unavailable"
    source_status = "available" if pkg_text else "unavailable"

    findings = Findings()
    check_metadata(meta, findings, raw_meta)
    check_pkgbuild(pkg_text, pkgname, trusted_csv, findings)
    if source_status == "unavailable":
        findings.add("UNKNOWN_SOURCE", "无法读取 PKGBUILD，源码未经审计", "PKGBUILD=<unavailable>")

    # UNKNOWN_SOURCE 是状态标记（无分值），闸门负责按 BLOCK 升级处理
    score = min(100, sum(RULE_SCORES.get(f["id"], 0) for f in findings.items))
    has_critical = any(f["id"] in CRITICAL_RULES for f in findings.items)
    if metadata_status == "unavailable" and source_status == "unavailable":
        verdict = "BLOCK"
    elif has_critical or score >= block_score:
        verdict = "BLOCK"
    elif source_status == "unavailable":
        verdict = "REVIEW"
    elif score >= 30:
        verdict = "REVIEW"
    else:
        verdict = "ALLOW"

    return {
        "package": pkgname,
        "version": version,
        "score": score,
        "verdict": verdict,
        "findings": findings.items,
        "metadata_status": metadata_status,
        "source_status": source_status,
    }


def parse_meta(raw: str, parser: argparse.ArgumentParser) -> dict:
    if not raw.strip():
        return {}
    try:
        value = json.loads(raw)
    except json.JSONDecodeError as exc:
        parser.error(f"--meta must be valid JSON: {exc}")
    if not isinstance(value, dict):
        parser.error("--meta must be a JSON object")
    return value


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Static PKGBUILD risk analyzer (never executes PKGBUILD)")
    parser.add_argument("--pkgbuild", required=True, help="PKGBUILD 文本路径")
    parser.add_argument("--srcinfo", default="", help="可选 .SRCINFO 路径（缺失时忽略）")
    parser.add_argument("--meta", default="", help="AUR RPC 元数据 JSON 对象")
    parser.add_argument("--trusted-domains", default="", help="P6 可信域名 CSV")
    parser.add_argument("--block-score", type=int, default=60, help="BLOCK 阈值（默认 60）")
    args = parser.parse_args(argv)

    meta = parse_meta(args.meta, parser)
    result = analyze(args.pkgbuild, args.srcinfo, meta, args.meta,
                     args.trusted_domains, args.block_score)
    print(json.dumps(result, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
