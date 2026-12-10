# LX04_ASSISTANT_INSTALL_WINDOWS11_V1
# Installs the LX04 on-device assistant over authenticated USB ADB.
# It never writes raw partitions, never unlocks, never formats.
$ErrorActionPreference = 'Stop'

$AdbBin       = if ($env:ADB_BIN)        { $env:ADB_BIN }        else { 'adb' }
$Lx04Serial   = if ($env:LX04_SERIAL)    { $env:LX04_SERIAL }    else { '' }
$Lx04Client   = if ($env:LX04_CLIENT)    { $env:LX04_CLIENT }    else { '' }
$Lx04Src      = if ($env:LX04_SRC)       { $env:LX04_SRC }       else { '' }
$Lx04Config   = if ($env:LX04_CONFIG)    { $env:LX04_CONFIG }    else { '' }
$DisableOta   = if ($env:LX04_DISABLE_OTA) { $env:LX04_DISABLE_OTA } else { '1' }
$Reboot       = if ($env:LX04_REBOOT)    { $env:LX04_REBOOT }    else { '0' }
$Force        = if ($env:LX04_FORCE)     { $env:LX04_FORCE }     else { '0' }
$Yes          = if ($env:LX04_YES)       { $env:LX04_YES }       else { '0' }

$Base = '/data/adb/lx04-assistant'
$Hook = '/data/adb/service.d/90-lx04-assistant.sh'

# Device-side shell scripts must use LF; CRLF breaks /system/bin/sh.
function Write-LfFile([string]$Path) {
    $text = $input | Out-String
    $text = $text -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($Path, $text, [System.Text.Encoding]::ASCII)
}
function Say([string]$Text) { Write-Host $Text }
function Die([string]$Text) { Write-Host "STOP: $Text" -ForegroundColor Red; exit 1 }

function Confirm([string]$Text) {
    if ($Yes -eq '1') { return $true }
    $answer = Read-Host "$Text [y/N]"
    return ($answer -in @('y', 'Y'))
}

if (-not (Get-Command $AdbBin -ErrorAction SilentlyContinue)) { Die 'adb not found; install official Platform-Tools' }
& $AdbBin start-server | Out-Null

# Windows can have several Android tools competing for one USB device.
# An isolated ADB server port keeps this run off the default 5037 transport.
if (-not $env:ANDROID_ADB_SERVER_PORT -and -not $env:ADB_SERVER_SOCKET) {
    $env:ANDROID_ADB_SERVER_PORT = '5044'
}

# 1) Resolve exactly one LX04; never fall back to the first device in the list.
$target = ''
if ($Lx04Serial) {
    $target = $Lx04Serial
} else {
    foreach ($line in (& $AdbBin devices | Select-Object -Skip 1)) {
        if (-not $line.Trim()) { continue }
        $serial = ($line -split '\s+')[0]
        $model  = (& $AdbBin -s $serial shell getprop ro.product.model 2>$null | Out-String).Trim()
        $device = (& $AdbBin -s $serial shell getprop ro.product.device 2>$null | Out-String).Trim()
        if ($model -eq 'LX04' -and $device -eq 'mi_lx04') {
            if ($target) { Die 'two LX04 devices attached; set LX04_SERIAL' }
            $target = $serial
        }
    }
}
if (-not $target) { Die 'no LX04 with authenticated ADB found' }
Say "TARGET $target"

function Adb([string[]]$Arguments) { & $AdbBin -s $target @Arguments }

# 2) Identity and root gate.
$model    = (Adb @('shell', 'getprop', 'ro.product.model')  | Out-String).Trim()
$device   = (Adb @('shell', 'getprop', 'ro.product.device') | Out-String).Trim()
$identity = (Adb @('shell', 'id') | Out-String).Trim()
if ($model -ne 'LX04' -or $device -ne 'mi_lx04') { Die "identity mismatch: $model/$device" }
if ($identity -notmatch 'uid=0\(root\)') { Die "shell is not root: $identity" }
$slot   = (Adb @('shell', 'getprop', 'ro.boot.slot_suffix') | Out-String).Trim()
$secure = (Adb @('shell', 'getprop', 'ro.adb.secure') | Out-String).Trim()
Say "ROOT_OK slot=$slot adb_secure=$secure"

# 3) Build the client only if a source tree and a Go toolchain are provided.
if (-not $Lx04Client -and $Lx04Src) {
    if (-not (Get-Command go -ErrorAction SilentlyContinue)) { Die 'go not found; set LX04_CLIENT to a prebuilt binary' }
    $Lx04Client = Join-Path ([System.IO.Path]::GetTempPath()) 'lx04-assistant'
    Push-Location $Lx04Src
    try {
        $env:CGO_ENABLED = '0'; $env:GOOS = 'linux'; $env:GOARCH = 'arm'; $env:GOARM = '7'
        & go build -trimpath -ldflags '-s -w' -o $Lx04Client .
    } finally { Pop-Location }
}
if (-not $Lx04Client -or -not (Test-Path $Lx04Client)) { Die 'LX04_CLIENT binary missing' }
if (-not $Lx04Config -or -not (Test-Path $Lx04Config)) { Die 'LX04_CONFIG private json missing' }

function LocalSha([string]$Path) { (Get-FileHash -Algorithm SHA256 -Path $Path).Hash.ToLower() }
function RemoteSha([string]$Path) {
    $value = (Adb @('shell', "sha256sum $Path") | Out-String).Trim()
    return ($value -split '\s+')[0]
}

# 4) Refuse to overwrite an existing install unless explicitly forced.
& $AdbBin -s $target shell "test -e $Base" 2>$null | Out-Null
$existsCode = $LASTEXITCODE
if ($existsCode -eq 0) {
    if ($Force -ne '1') { Die "$Base exists; set LX04_FORCE=1 after backing it up" }
}

if (-not (Confirm "Stage runtime into $Base and disable the OTA updater on this LX04?")) { exit 0 }

Adb @('shell', "umask 077; mkdir -p $Base /data/adb/service.d; chmod 700 $Base") | Out-Null

# 5) Binary transport only: adb push, never a shell stdin pipe.
$tmpRun = Join-Path ([System.IO.Path]::GetTempPath()) 'lx04-run.sh'
@'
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
'@ | Write-LfFile $tmpRun

function StageFile([string]$Source, [string]$Remote, [string]$Final, [string]$Mode) {
    Adb @('push', $Source, $Remote) | Out-Null
    $want = LocalSha $Source
    $got  = RemoteSha $Remote
    if ($want -ne $got) { Die "hash mismatch on $Remote ($want vs $got)" }
    Adb @('shell', "chmod $Mode $Remote && chown 0:0 $Remote && mv $Remote $Final") | Out-Null
    Say "STAGED $Final $Mode $got"
}

StageFile $Lx04Client "$Base/lx04-assistant.new" "$Base/lx04-assistant" '755'
StageFile $Lx04Config "$Base/config.json.new"    "$Base/config.json"    '600'
StageFile $tmpRun     "$Base/run.sh.new"         "$Base/run.sh"         '755'

$tmpHook = Join-Path ([System.IO.Path]::GetTempPath()) 'lx04-hook.sh'
@'
#!/system/bin/sh
# LX04_ASSISTANT_SERVICE_V1
BASE=/data/adb/lx04-assistant
[ -f "$BASE/run.sh" ] || exit 0
[ ! -f "$BASE/disabled" ] || exit 0
/system/bin/sh "$BASE/run.sh" </dev/null >>"$BASE/supervisor.log" 2>&1 &
'@ | Write-LfFile $tmpHook
StageFile $tmpHook "$Hook.new" "$Hook" '755'

# 7) OTA: disable the updater, keep the APK installed so it can be re-enabled.
if ($DisableOta -eq '1') {
    Adb @('shell', 'pm disable-user --user 0 com.xiaomi.mico.romupdate') | Out-Null
    Adb @('shell', 'am force-stop com.xiaomi.mico.romupdate') | Out-Null
    $state = (Adb @('shell', 'dumpsys package com.xiaomi.mico.romupdate') | Select-String -Pattern 'enabled=' -SimpleMatch | Select-Object -First 1)
    Say "OTA $state"
    Say 'RE_ENABLE pm default-state --user 0 com.xiaomi.mico.romupdate'
}

# 8) Start now, then prove one instance and a live status.
Adb @('shell', "sh $Hook") | Out-Null
Start-Sleep -Seconds 4
$clientPid = (Adb @('shell', "cat $Base/client.pid") 2>$null | Out-String).Trim()
Say "CLIENT_PID $(if ($clientPid) { $clientPid } else { 'none' })"

# 9) Optional reboot proof: new boot_id, root again, hook ran by itself.
if ($Reboot -eq '1') {
    $before = (Adb @('shell', 'cat', '/proc/sys/kernel/random/boot_id') | Out-String).Trim()
    Say "BOOT_ID_BEFORE $before"
    Adb @('reboot') | Out-Null
    Start-Sleep -Seconds 20
    & $AdbBin -s $target wait-for-device
    $after = (Adb @('shell', 'cat', '/proc/sys/kernel/random/boot_id') | Out-String).Trim()
    while ((Adb @('shell', 'getprop', 'sys.boot_completed') | Out-String).Trim() -ne '1') { Start-Sleep -Seconds 2 }
    if ($before -eq $after) { Die 'boot_id did not change' }
    if ((Adb @('shell', 'id') | Out-String).Trim() -notmatch 'uid=0\(root\)') { Die 'root lost after reboot' }
    $pid2 = (Adb @('shell', "cat $Base/client.pid") 2>$null | Out-String).Trim()
    Say "BOOT_ID_AFTER $after ROOT_OK CLIENT_PID $pid2"
    if (-not $pid2) { Die 'client did not start from service.d' }
}

Say 'DONE; no raw partition was written'
