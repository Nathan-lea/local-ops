# 可疑连接排查与处置工具集 (susconn)

发现服务器存在不明远程 IP 连接时，用本工具集完成「排查 → 取证 → 隔离」三步闭环。
全部脚本为纯 bash，优先使用系统自带命令（`ss`/`lsof`/`ps`/`tcpdump`/`iptables`），
无需联网或安装额外软件即可运行；增强功能（falco/auditd/VirusTotal）为可选。

## 目录结构

```
susconn/
├── lib.sh        # 共用辅助函数（颜色、私有网段判断、可疑评分等）
├── scan.sh       # 1. 通用排查脚本（只读，无副作用）
├── forensics.sh  # 2. 取证研判脚本（抓包 + 进程证据 + 报告）
├── isolate.sh    # 3. 处置隔离脚本（封 IP + 杀进程 + 清持久化）
├── handle.sh     # 4. 一键串联：取证 → 研判 → 隔离（单条可疑连接）
└── README.md     # 本文档
```

## 环境要求

- Linux，内核支持 `ss`（`iproute2` 包，主流发行版默认自带）
- `bash` 4+
- `tcpdump`、`lsof` 用于取证脚本（未安装时取证脚本会跳过对应步骤）
- 处置/取证脚本需 **root** 权限（脚本内已用 `need_root` 检查）
- 建议放 `/root/susconn` 或 `~/susconn`，并 `chmod +x *.sh`

---

## 1. scan.sh —— 通用排查（只读、安全）

列出所有 **外部** established 连接，关联进程信息，并按规则打分标色。

```bash
./scan.sh                 # 一次性扫描
./scan.sh --watch        # 清屏后每 10s 刷新（Ctrl-C 退出）
./scan.sh --watch --interval 30
```

输出示例：
```
===== 外部连接排查 2026-07-14 10:53 =====
SEV    LOCAL                 PEER                  PID      USER    BIN/CMD
LOW    ...                                      1234     root    /usr/sbin/sshd
HIGH   10.0.2.15:22          1.2.3.4:4444         8841     root    /tmp/.x9 /tmp/.x9 -k
       └─ 标记: 可疑目录:/tmp/.x9;C2端口:4444
```

### 可疑评分规则（suspicious_score，lib.sh）
| 条件 | 加分 | 说明 |
|------|------|------|
| 二进制位于 `/tmp /dev/shm /var/tmp /home/*/. /root/. /proc /mnt /run/shm` | +3 | 恶意程序常见落盘位置 |
| root 运行但路径异常 | +1 | |
| 目标端口命中 C2 端口表（4444/5555/6667/8443/9999/31337/1234/666/1080/9030/6666/4445） | +2 | |
| 单进程外部连接数 ≥ 5 | +2 | 批量外连特征 |

判定：总分 ≥ 5 为 **HIGH**（红），≥ 3 为 **MED**（黄），否则 **LOW**（绿）。

> 说明：`scan.sh` 不会改动任何系统状态，可放心高频运行。它默认排除了本机 22 端口的
> 正常 SSH 入站，避免刷屏；如需看全部连接去掉脚本里的 `state established` 过滤即可。

---

## 2. forensics.sh —— 取证研判

对指定 `pid` 或 `IP` 做取证，生成可归档的证据包。

```bash
./forensics.sh <IP>          # 按 IP 取证，抓包 60s
./forensics.sh <pid>         # 按进程 PID 取证（自动反查其 IP）
./forensics.sh <IP> 120      # 抓包 120s
```

产物：`./forensics-<时间戳>/`
- `report.md`：连接、进程 exe/cmdline/sha256/user/cwd/启动时间、lsof、fd、持久化排查
- `<IP>.pcap`：tcpdump 抓包，可用 Wireshark 分析具体通信内容

研判建议：
- 二进制 sha256 可提交 VirusTotal / 内部威胁情报比对
- 若 `cwd` 在 `/tmp`、启动时间与异常连接时间吻合、且为 root，基本可判定为恶意
- 高可疑时，**重装系统比尝试清理更可靠**（云主机用快照 + 重置密钥）

---

## 3. isolate.sh —— 处置隔离

**有副作用**，默认 `--dry-run`（只预览），加 `--yes` 才真正执行。

```bash
./isolate.sh <恶意IP>            # 预览：封禁 + 杀进程
./isolate.sh <恶意IP> --yes      # 真正封禁并 kill 关联进程
./isolate.sh --pid <PID> --yes   # 直接按 PID 处置
./isolate.sh <IP> --yes --clean  # 额外打印持久化清理清单（逐项人工确认）
```

执行动作：
1. `iptables -I INPUT -s <IP> -j DROP` 与 `OUTPUT -d <IP> -j DROP` —— 双向断联
2. `kill -9` 所有关联进程
3. `--clean` 时打印 cron / systemd / `~/.ssh/authorized_keys` 复核清单（**不自动删**，防误伤）

> 安全设计：持久化清理**默认不做**，仅在显式 `--clean` 时给出人工复核指引。
> 因为自动删除 cron/systemd 单元可能误删正常服务，故交由管理员确认。

---

## 4. handle.sh —— 一键串联（取证 → 研判 → 隔离）

针对**单条**可疑连接，把前三个脚本串起来：先取证、再打分、最后询问是否隔离。

```bash
./handle.sh <IP>              # 取证 + 研判，交互确认后再隔离
./handle.sh --pid <PID>       # 按进程 PID 处置（自动反查其 IP）
./handle.sh <IP> --yes        # 取证后直接隔离（非交互，仍需 root）
./handle.sh <IP> --clean      # 隔离时附带持久化清理清单
```

执行流程：
1. 调用 `forensics.sh` 抓包 60s 并收集进程证据（生成 `forensics-<时间戳>/`）
2. 对该 IP/PID 的所有连接做可疑评分并汇总「综合风险评分」与结论（LOW/MED/HIGH）
3. 非 `--yes` 时交互询问 `y/N`；确认后调用 `isolate.sh --yes` 封禁并 kill

> 设计取舍：默认**交互确认**才隔离，避免误杀正常连接；`--yes` 用于已在别处确认恶意的场景。
> 取证产物始终保留，即使跳过隔离也可事后人工处置。

---

## 标准处置流程（推荐顺序）

1. **排查**：`./scan.sh --watch` 找出可疑 IP/PID，记录 HIGH/MED 项。
2. **取证**：`./forensics.sh <pid|IP>` 生成报告与 pcap，确认恶意。
3. **隔离**：`./isolate.sh <IP> --yes`（确认恶意后）断联并杀进程。
4. **清理**：人工复核 `isolate.sh --clean` 给出的持久化清单，清除后门。
5. **收尾**：若是入侵，排查入口（弱口令 / 暴露的 Redis/SSH / 漏洞服务），
   重置所有密钥与密码，必要时整机重装。

## 威胁情报（可选，离线优先）

脚本默认不联网。确认恶意 IP/样本后，可在外网机器查询：
- AbuseIPDB: https://www.abuseipdb.com
- VirusTotal: https://www.virustotal.com
- 样本 sha256 提交沙箱（如 Any.Run / Hybrid Analysis）

如需在 `forensics.sh` 中自动查 VirusTotal，可加 `--vt-api-key <KEY>` 参数并调用其 API，
本文档版本为离线版，便于在隔离环境使用。

## 注意事项

- 所有脚本已通过 `bash -n` 语法检查。
- `isolate.sh` / `forensics.sh` 需 root；`scan.sh` 普通用户也能跑（但部分 /proc 信息受限）。
- `iptables` 规则重启后失效；若需持久化，用 `iptables-save` 或发行版的 netfilter 持久化机制。
- 误封自己 IP 时，用 `iptables -D INPUT -s <IP> -j DROP` 与对应 OUTPUT 规则解除。
- 本工具集提供证据与便捷操作，**最终判定与处置责任在管理员**。
