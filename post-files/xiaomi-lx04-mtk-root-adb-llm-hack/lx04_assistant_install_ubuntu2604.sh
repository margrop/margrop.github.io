#!/usr/bin/env bash
# LX04_ASSISTANT_INSTALL_UBUNTU2604_V1
# Installs the LX04 on-device assistant over authenticated USB ADB.
# It never writes raw partitions, never unlocks, never formats.
set -euo pipefail

ADB_BIN="${ADB_BIN:-adb}"
LX04_SERIAL="${LX04_SERIAL:-}"
LX04_CLIENT="${LX04_CLIENT:-}"
LX04_SRC="${LX04_SRC:-}"
LX04_CONFIG="${LX04_CONFIG:-}"
LX04_DISABLE_OTA="${LX04_DISABLE_OTA:-1}"
LX04_REBOOT="${LX04_REBOOT:-0}"
LX04_FORCE="${LX04_FORCE:-0}"
LX04_YES="${LX04_YES:-0}"
BASE="/data/adb/lx04-assistant"
HOOK="/data/adb/service.d/90-lx04-assistant.sh"

say() { printf '%s\n' "$*"; }
die() { printf 'STOP: %s\n' "$*" >&2; exit 1; }
confirm() {
  [ "$LX04_YES" = "1" ] && return 0
  local answer
  read -r -p "$1 [y/N] " answer
  case "$answer" in y|Y) return 0 ;; *) return 1 ;; esac
}

command -v "$ADB_BIN" >/dev/null || die "adb not found; install official Platform-Tools"
"$ADB_BIN" start-server >/dev/null

# 1) Resolve exactly one LX04; never fall back to the first device in the list.
target=""
if [ -n "$LX04_SERIAL" ]; then
  target="$LX04_SERIAL"
else
  while read -r serial _; do
    [ -n "$serial" ] || continue
    [ "$serial" = "List" ] && continue
    model="$("$ADB_BIN" -s "$serial" shell getprop ro.product.model 2>/dev/null | tr -d '\r')"
    device="$("$ADB_BIN" -s "$serial" shell getprop ro.product.device 2>/dev/null | tr -d '\r')"
    if [ "$model" = "LX04" ] && [ "$device" = "mi_lx04" ]; then
      [ -z "$target" ] || die "two LX04 devices attached; set LX04_SERIAL"
      target="$serial"
    fi
  done < <("$ADB_BIN" devices | tail -n +2)
fi
[ -n "$target" ] || die "no LX04 with authenticated ADB found"
say "TARGET $target"

adb() { "$ADB_BIN" -s "$target" "$@"; }

# 2) Identity and root gate.
model="$(adb shell getprop ro.product.model | tr -d '\r')"
device="$(adb shell getprop ro.product.device | tr -d '\r')"
identity="$(adb shell id | tr -d '\r')"
[ "$model" = "LX04" ] && [ "$device" = "mi_lx04" ] || die "identity mismatch: $model/$device"
case "$identity" in *"uid=0(root)"*) ;; *) die "shell is not root: $identity" ;; esac
slot="$(adb shell getprop ro.boot.slot_suffix | tr -d '\r')"
secure="$(adb shell getprop ro.adb.secure | tr -d '\r')"
say "ROOT_OK slot=$slot adb_secure=$secure"

# 3) Build the client only if a source tree and a Go toolchain are provided.
if [ -z "$LX04_CLIENT" ] && [ -n "$LX04_SRC" ]; then
  command -v go >/dev/null || die "go not found; set LX04_CLIENT to a prebuilt binary"
  LX04_CLIENT="$(mktemp -d)/lx04-assistant"
  ( cd "$LX04_SRC" && CGO_ENABLED=0 GOOS=linux GOARCH=arm GOARM=7 \
      go build -trimpath -ldflags='-s -w' -o "$LX04_CLIENT" . )
fi
[ -n "$LX04_CLIENT" ] && [ -f "$LX04_CLIENT" ] || die "LX04_CLIENT binary missing"
[ -n "$LX04_CONFIG" ] && [ -f "$LX04_CONFIG" ] || die "LX04_CONFIG private json missing"

local_sha() { sha256sum "$1" | awk '{print $1}'; }
remote_sha() { adb shell "sha256sum $1" | awk '{print $1}' | tr -d '\r'; }

# 4) Refuse to overwrite an existing install unless explicitly forced.
if adb shell "test -e $BASE" >/dev/null 2>&1; then
  [ "$LX04_FORCE" = "1" ] || die "$BASE exists; set LX04_FORCE=1 after backing it up"
fi

confirm "Stage runtime into $BASE and disable the OTA updater on this LX04?" || exit 0

adb shell "umask 077; mkdir -p $BASE /data/adb/service.d; chmod 700 $BASE"

# 5) Binary transport only: never pipe binaries through adb shell stdin.
tmp_run="$(mktemp)"
cat >"$tmp_run" <<'RUNSH'
#!/system/bin/sh
BASE=/data/adb/lx04-assistant
BIN=$BASE/lx04-assistant
export HOME=$BASE
export SSL_CERT_DIR=/system/etc/security/cacerts
export GOMAXPROCS=1
export TZ=Asia/Shanghai
export PATH=/system/bin:/system/xbin:/sbin
if [ "${1:-}" != "--locked" ]; then
    exec /data/adb/magisk/busybox flock -n "$BASE/supervisor.lock" /system/bin/sh "$0" --locked
fi
echo $$ > "$BASE/supervisor.pid"
child=
cleanup() {
    [ -z "$child" ] || kill -TERM "$child" 2>/dev/null
    [ -z "$child" ] || wait "$child" 2>/dev/null
    "$BIN" -config "$BASE/config.json" -restore-audio >/dev/null 2>&1
    rm -f "$BASE/client.pid" "$BASE/supervisor.pid"
}
trap cleanup EXIT
trap 'exit 0' INT TERM
while [ "$(getprop sys.boot_completed)" != 1 ]; do sleep 2; done
while [ ! -f "$BASE/disabled" ]; do
    "$BIN" -config "$BASE/config.json" -listen 0.0.0.0:8080 >>"$BASE/runtime.log" 2>&1 &
    child=$!
    echo "$child" > "$BASE/client.pid"
    wait "$child"
    code=$?
    child=
    echo "$(date) client exited code=$code; retry in 5 seconds"
    sleep 5
done
RUNSH

stage_file() {
  local src="$1" remote="$2" final="$3" mode="$4"
  adb push "$src" "$remote" >/dev/null
  local want got
  want="$(local_sha "$src")"
  got="$(remote_sha "$remote")"
  [ "$want" = "$got" ] || die "hash mismatch on $remote ($want vs $got)"
  adb shell "chmod $mode $remote && chown 0:0 $remote && mv $remote $final"
  say "STAGED $final $mode $got"
}

stage_file "$LX04_CLIENT" "$BASE/lx04-assistant.new" "$BASE/lx04-assistant" 755
stage_file "$LX04_CONFIG" "$BASE/config.json.new" "$BASE/config.json" 600
stage_file "$tmp_run"    "$BASE/run.sh.new"        "$BASE/run.sh"        755

# 6) Autostart hook: service.d is executed by the Magisk boot stages.
tmp_hook="$(mktemp)"
cat >"$tmp_hook" <<'HOOKSH'
#!/system/bin/sh
# LX04_ASSISTANT_SERVICE_V1
BASE=/data/adb/lx04-assistant
[ -f "$BASE/run.sh" ] || exit 0
[ ! -f "$BASE/disabled" ] || exit 0
/system/bin/sh "$BASE/run.sh" </dev/null >>"$BASE/supervisor.log" 2>&1 &
HOOKSH
adb push "$tmp_hook" "$HOOK.new" >/dev/null
want="$(local_sha "$tmp_hook")"
got="$(remote_sha "$HOOK.new")"
[ "$want" = "$got" ] || die "hook hash mismatch"
adb shell "chmod 755 $HOOK.new && chown 0:0 $HOOK.new && mv $HOOK.new $HOOK"
say "HOOK $HOOK $got"

# 7) OTA: disable the updater, keep the APK installed so it can be re-enabled.
if [ "$LX04_DISABLE_OTA" = "1" ]; then
  adb shell "pm disable-user --user 0 com.xiaomi.mico.romupdate" >/dev/null || true
  adb shell "am force-stop com.xiaomi.mico.romupdate" >/dev/null || true
  state="$(adb shell dumpsys package com.xiaomi.mico.romupdate | grep -m1 'enabled=' | tr -d '\r')"
  say "OTA $state"
  say "RE_ENABLE pm default-state --user 0 com.xiaomi.mico.romupdate"
fi

# 8) Start now, then prove one instance and a live status.
adb shell "sh $HOOK" >/dev/null
sleep 4
pid="$(adb shell "cat $BASE/client.pid" 2>/dev/null | tr -d '\r')"
say "CLIENT_PID ${pid:-none}"
adb shell "grep -c 'native ASR reader connected' $BASE/runtime.log 2>/dev/null" | tr -d '\r' || true

# 9) Optional reboot proof: new boot_id, root again, hook ran by itself.
if [ "$LX04_REBOOT" = "1" ]; then
  before="$(adb shell cat /proc/sys/kernel/random/boot_id | tr -d '\r')"
  say "BOOT_ID_BEFORE $before"
  adb reboot
  sleep 20
  "$ADB_BIN" -s "$target" wait-for-device
  after="$(adb shell cat /proc/sys/kernel/random/boot_id | tr -d '\r')"
  while [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" != "1" ]; do sleep 2; done
  [ "$before" != "$after" ] || die "boot_id did not change"
  case "$(adb shell id | tr -d '\r')" in *"uid=0(root)"*) ;; *) die "root lost after reboot" ;; esac
  pid2="$(adb shell "cat $BASE/client.pid" 2>/dev/null | tr -d '\r')"
  say "BOOT_ID_AFTER $after ROOT_OK CLIENT_PID ${pid2:-none}"
  [ -n "$pid2" ] || die "client did not start from service.d"
fi

say "DONE; no raw partition was written"
