#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**只读**。查 184 sshd 配置，定位 scp/密码登录被 denied 的原因。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"

{
  echo "### server: $SERVER host=$(hostname) user=$(whoami)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 只读：sshd 配置与登录限制"

  echo
  echo "===== 1. sshd 实际生效配置（sshd -T 是最终值）====="
  (sshd -T 2>/dev/null || /usr/sbin/sshd -T 2>/dev/null) | grep -iE '^(permitrootlogin|passwordauthentication|pubkeyauthentication|kbdinteractiveauthentication|challengeresponseauthentication|usepam|allowusers|denyusers|allowgroups|denygroups|port|listenaddress|permitemptypasswords)' | head -20

  echo
  echo "===== 2. 关键配置文件路径与内容（grep 非注释行）====="
  for f in /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; do
    [ -f "$f" ] || continue
    echo "--- $f ---"
    grep -vE '^\s*#|^\s*$' "$f" 2>/dev/null | grep -iE 'permitrootlogin|passwordauth|pubkey|kbdinteractive|usepam|allowusers|denyusers|allowgroups|denygroups|port|match|permitempty' | head -20
  done

  echo
  echo "===== 3. Match 段（可能对某用户/来源限制）====="
  grep -rniE '^\s*match' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/ 2>/dev/null | head

  echo
  echo "===== 4. root 账户状态 / 是否锁定 ====="
  passwd -S root 2>/dev/null
  grep -E '^root:' /etc/shadow 2>/dev/null | cut -d: -f1,2 | sed 's/:.*/: [hash present or locked]/'
  echo "-- root shell --"; getent passwd root

  echo
  echo "===== 5. PAM 是否限制（access.conf / faillock）====="
  grep -vE '^\s*#|^\s*$' /etc/security/access.conf 2>/dev/null | head
  echo "-- faillock（可能因失败次数被锁）--"
  faillock --user root 2>/dev/null | head || echo "无 faillock 或未锁"
  echo "-- pam sshd 里的限制项 --"
  grep -vE '^\s*#|^\s*$' /etc/pam.d/sshd 2>/dev/null | grep -iE 'deny|fail|access|tally' | head

  echo
  echo "===== 6. sshd 服务运行 / 监听端口 ====="
  ss -ltnp 2>/dev/null | grep -E ':22|sshd' | head
  systemctl is-active sshd 2>/dev/null || systemctl is-active ssh 2>/dev/null
  echo "-- sshd 版本 --"; ssh -V 2>&1

  echo
  echo "===== 7. 最近 sshd 登录失败日志（看拒绝原因）====="
  (journalctl -u sshd --no-pager -n 40 2>/dev/null || journalctl -u ssh --no-pager -n 40 2>/dev/null || tail -40 /var/log/secure 2>/dev/null) | grep -iE 'denied|failed|invalid|refused|not allowed|authentication|Accepted|Failed password' | tail -25

  echo
  echo "===== 8. 磁盘（184 作为接收端余量）====="
  df -h / /home 2>/dev/null | grep -vE '^tmpfs'
} 2>&1 | tee "$OUT"

STATUS=${PIPESTATUS[0]}
printf '\n### exit: %s\n' "$STATUS" | tee -a "$OUT"
echo "结果已写入: $OUT"
