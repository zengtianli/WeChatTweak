#!/bin/zsh
# Round-trip the built CLI on a copy of an official WeChat.app sample.
# Usage: roundtrip.sh <pristine WeChat.app> <workdir>
# Build first: swift build -c release. Samples: unpacked official WeChat dmgs (not in the repo).
set -u
# The copy shares the real WeChat's bundle id: never reset the real WeChat's privacy grants.
export WECHATTWEAK_KEEP_PRIVACY_GRANTS=1
SRC=$1; WORK=$2
HERE=${0:A:h}; ROOT=${HERE:h:h}
CLI=${WECHATTWEAK_CLI:-$ROOT/.build/release/wechattweak}
CFG=${WECHATTWEAK_CONFIG:-$ROOT/config.json}
CHK=$HERE/points.py
rm -rf "$WORK"; mkdir -p "$WORK"
APP="$WORK/WeChat.app"
cp -cR "$SRC" "$APP" || exit 1
fail=0
state() {  # prints silent/keeptip/update/active from doctor --json
  "$CLI" doctor --app "$APP" --config "$CFG" --json 2>/dev/null | python3 -c '
import json,sys; d=json.load(sys.stdin)
print("silent=%s keeptip=%s update=%s ents_ok=%s variants=%s" % (d.get("anti_revoke_silent"), d.get("anti_revoke_keeptip"), d.get("update_block"), d.get("entitlements_ok"), d.get("available_variants")))'
}
step() {  # step <label> <expect-substring> <cmd...>
  local label=$1 want=$2; shift 2
  if ! "$@" >"$WORK/$label.log" 2>&1; then echo "[$label] command FAILED"; tail -5 "$WORK/$label.log"; fail=1; return; fi
  if grep -q "cleared WeChat's old" "$WORK/$label.log"; then echo "[$label] ABORT: real WeChat privacy grants were touched"; exit 3; fi
  local s; s=$(state)
  local v; v=$(codesign --verify --deep --strict "$APP" 2>&1 && echo sig=ok || echo sig=BAD)
  if [[ "$s" == *"$want"* && "$v" == *sig=ok* ]]; then echo "[$label] ok  $s $v"; else echo "[$label] MISMATCH want '$want' got: $s $v"; fail=1; fi
}
echo "[pristine] $(state)"
step silent        "silent=patched keeptip=pristine update=patched"   "$CLI" patch --app "$APP" --config "$CFG" --variant silent
step keeptip       "keeptip=patched update=patched"    "$CLI" patch --app "$APP" --config "$CFG" --variant keeptip
step keeptip-again "keeptip=patched update=patched"                   "$CLI" patch --app "$APP" --config "$CFG" --variant keeptip
step back-silent   "silent=patched keeptip=pristine update=patched"   "$CLI" patch --app "$APP" --config "$CFG" --variant silent
step keeptip2      "keeptip=patched update=patched"                   "$CLI" patch --app "$APP" --config "$CFG" --variant keeptip
step restore       "silent=pristine keeptip=pristine update=pristine" "$CLI" restore --app "$APP" --config "$CFG"
step restore-again "silent=pristine keeptip=pristine update=pristine" "$CLI" restore --app "$APP" --config "$CFG"
python3 -I "$CHK" "$CFG" "$SRC" "$APP" || fail=1
echo "RESULT: $([[ $fail == 0 ]] && echo PASS || echo FAIL)"
