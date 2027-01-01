#!/bin/zsh
# Patch / switch / restore the built CLI, as an ordinary user, on a WeChat.app that really belongs to
# root (the App Store case), without sudo and without touching /Applications.
# Usage: root-owned.sh <pristine WeChat.app> <workdir>      Build first: swift build -c release.
#
# The bundle is put on a private APFS disk image mounted with ownership honoured. While the image is
# detached, root_image.py rewrites the owner in the inodes of that image file; mounted again, the kernel
# treats the bundle as root's: this user can neither write, move out nor delete it.
# Never pass -uid/-gid to hdiutil here: it opens the system password dialog.
set -u
export WECHATTWEAK_KEEP_PRIVACY_GRANTS=1   # the copy shares the real WeChat's bundle id
SRC=$1; WORK=$2
HERE=${0:A:h}; ROOT=${HERE:h:h}
CLI=${WECHATTWEAK_CLI:-$ROOT/.build/release/wechattweak}
CFG=${WECHATTWEAK_CONFIG:-$ROOT/config.json}
mkdir -p "$WORK" || exit 1
WORK=${WORK:A}; IMG=$WORK/root-owned.dmg; MNT=$WORK/volume; APPS=$MNT/Applications; APP=$APPS/WeChat.app
[[ -e $IMG ]] && { echo "$IMG exists"; exit 1 }
mount_image() { hdiutil attach "$IMG" -nobrowse -owners on -mountpoint "$MNT" </dev/null >/dev/null 2>&1 }
unmount_image() { hdiutil detach "$MNT" </dev/null >/dev/null 2>&1 || { sleep 2; hdiutil detach -force "$MNT" </dev/null >/dev/null 2>&1 } }
trap 'unmount_image; rm -rf "$IMG" "$MNT"' EXIT
mkdir -p "$MNT"
hdiutil create -size ${IMAGE_SIZE:-6g} -type UDIF -layout NONE -fs APFS -volname WeChatTweakRoot "$IMG" </dev/null >/dev/null 2>&1 || exit 1
mount_image || exit 1
mkdir "$APPS" && chgrp admin "$APPS" && chmod 775 "$APPS"
cp -Rp "$SRC" "$APP" && chgrp -R staff "$APP" || exit 1
chmod -R go-w "$APP"
# App Store shape: a receipt and the attributes the App Store puts on the bundle.
if [[ ! -e $APP/Contents/_MASReceipt ]]; then
  mkdir "$APP/Contents/_MASReceipt" && echo receipt > "$APP/Contents/_MASReceipt/receipt"
fi
xattr -w com.apple.appstore.storefront 143465 "$APP"
FILES=$(find "$APP" | wc -l)
unmount_image
python3 -I "$HERE/root_image.py" "$IMG" || exit 1
mount_image || exit 1

fail=0
check() { if [[ $2 == $3 ]]; then echo "ok    $1: $2"; else echo "FAIL  $1: got '$2', want '$3'"; fail=1; fi }
field() { "$CLI" doctor --app "$APP" --config "$CFG" --json 2>/dev/null | python3 -I -c 'import json,sys; d=json.load(sys.stdin); print(*[json.dumps(d.get(k)) for k in sys.argv[1:]])' "$@" }
owner() { stat -f '%Su %i' "$1" }
run() { local label=$1; shift; local t=$SECONDS; "$CLI" "$@" --app "$APP" --config "$CFG" >"$WORK/$label.log" 2>&1; local rc=$?; check "$label exits" $rc 0; echo "      took $((SECONDS-t)) s"; [[ $rc == 0 ]] || tail -8 "$WORK/$label.log" }
free() { df -m "$MNT" | awk 'NR==2{print $4}' }
sums() { (cd "$1" && find . -type f -print0 | sort -z | xargs -0 shasum | shasum) }

check "files in the image" "$(find "$APP" | wc -l)" "$FILES"
check "files not owned by root" "$(find "$APP" ! -user root | wc -l | tr -d ' ')" 0
touch "$APP/Contents/x" 2>/dev/null; check "this user can write the bundle" "$([[ -e $APP/Contents/x ]] && echo yes || echo no)" no
ORIGINAL=$(owner "$APP"); SUMS=$(sums "$APP"); F0=$(free)
check "doctor before" "$(field writable write_blockers write_method)" 'true [] "replace"'
KEPT=$APPS/WeChat-$(defaults read "$APP/Contents/Info" CFBundleVersion)-before-wechattweak

run patch patch --variant keeptip
check "state" "$(field anti_revoke_keeptip writable write_method entitlements_ok install_channel)" '"patched" true "inPlace" true "appStore"'
check "patched copy belongs to" "$(stat -f %Su "$APP")" "$(id -un)"
check "signature" "$(codesign --verify --deep --strict "$APP" 2>&1 && echo valid)" valid
check "kept original (owner, inode)" "$(owner "$KEPT")" "$ORIGINAL"
check "left beside it" "$(ls -A "$APPS" | sort | tr '\n' ' ')" "${KEPT:t} WeChat.app "
check "App Store attribute" "$(xattr -p com.apple.appstore.storefront "$APP")" 143465
echo "      disk used by the replacement: $((F0-$(free))) MB of $(du -sm "$APP" | cut -f1) MB"
run switch patch --variant silent
check "state" "$(field anti_revoke_silent anti_revoke_keeptip)" '"patched" "pristine"'
run restore restore
check "original back (owner, inode)" "$(owner "$APP")" "$ORIGINAL"
check "content" "$(sums "$APP")" "$SUMS"
check "left beside it" "$(ls -A "$APPS" | tr '\n' ' ')" "WeChat.app "

echo "RESULT: $([[ $fail == 0 ]] && echo PASS || echo FAIL)"
exit $fail
