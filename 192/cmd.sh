#!/usr/bin/env bash
# Agent: 每次覆盖本文件，命令写进下方的标记区间。
# 本次：**写入（修 grub 引号 + 重启）**。分号被 grub 当命令分隔截断 → 给 disable_acs_redir 值加双引号，确保 amd_pstate 在同行；重启。
set -uo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SERVER="$(basename "$DIR")"
TS="$(date +%Y%m%d-%H%M%S)"
OUT="$DIR/tmp/$TS.log"
mkdir -p "$DIR/tmp"
GRUB=/boot/efi/EFI/openEuler/grub.cfg
ACS_PLAIN="pci=disable_acs_redir=82:00.0;82:04.0;84:00.0;87:00.0;e2:00.0;e2:04.0;e4:00.0;e7:00.0"
ACS_QUOTED='pci=disable_acs_redir="82:00.0;82:04.0;84:00.0;87:00.0;e2:00.0;e2:04.0;e4:00.0;e7:00.0"'

{
  echo "### server: $SERVER host=$(hostname)"
  echo "### time:   $(date -u +%Y-%m-%dT%H:%M:%SZ)"
  echo "### 写入：修 grub 引号(分号截断) + 重启"

  echo
  echo "===== 1. 备份 + 现状 ====="
  cp -a "$GRUB" "$GRUB.bak-$TS"
  echo "backup: $GRUB.bak-$TS"
  echo "--- 当前 cmdline ---"
  cat /proc/cmdline
  echo "--- grub.cfg 里含 disable_acs_redir 的行 ---"
  grep -n "disable_acs_redir" "$GRUB" | head -4

  echo
  echo "===== 2. 改 grub.cfg：给 disable_acs_redir 值加双引号，补 amd_pstate ====="
  python3 - "$GRUB" <<'PY'
import sys
p=sys.argv[1]
s=open(p).read()
old='pci=disable_acs_redir=82:00.0;82:04.0;84:00.0;87:00.0;e2:00.0;e2:04.0;e4:00.0;e7:00.0'
new='pci=disable_acs_redir="82:00.0;82:04.0;84:00.0;87:00.0;e2:00.0;e2:04.0;e4:00.0;e7:00.0"'
n=s.count(old)
print('occurrences:', n)
s=s.replace(old,new)
# 确保当前内核行有 amd_pstate=active（在含 disable_acs_redir 的行）
out=[]
for line in s.splitlines(True):
    if 'disable_acs_redir' in line and 'amd_pstate=active' not in line:
        line=line.rstrip('\n')+' amd_pstate=active\n'
    out.append(line)
s=''.join(out)
open(p,'w').write(s)
PY
  echo "--- 改后 grub.cfg 含 disable_acs_redir 的行 ---"
  grep -n "disable_acs_redir" "$GRUB" | head -4
  echo "--- amd_pstate 行 ---"
  grep -n "amd_pstate" "$GRUB" | head -4

  echo
  echo "===== 3. 校验 grub 语法（grub2-script-check 若可用） ====="
  which grub2-script-check grub-script-check 2>/dev/null && (grub2-script-check "$GRUB" 2>&1 | head -3; grub-script-check "$GRUB" 2>&1 | head -3) || echo "(无 script-check 工具，跳过)"

  echo
  echo "===== 4. 重启 ====="
  sync
  (sleep 5; systemctl reboot) &
  echo "reboot 已排队（5s 后）"
} 2>&1 | tee "$OUT"
echo "结果已写入: $OUT"
