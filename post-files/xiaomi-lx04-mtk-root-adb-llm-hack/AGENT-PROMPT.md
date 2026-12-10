# Agent work permit: LX04 on-device assistant install

This file is written for an Agent that is allowed to run local commands against one
already-rooted LX04 over USB ADB. It is not a flashing permit.

## Scope

Allowed:

- `adb push`, `adb shell chmod`, `adb shell chown`, `adb shell mv`;
- `adb shell pm disable-user --user 0 com.xiaomi.mico.romupdate`;
- `adb shell am force-stop com.xiaomi.mico.romupdate`;
- `adb reboot` only for the explicit reboot proof;
- reading properties, logs, hashes, and package state.

Forbidden without a separate human decision:

- any raw partition write, including boot_a / boot_b / seccfg / system / vendor / userdata;
- unlock, lock-state change, format, erase, RPMB operations;
- overwriting an existing `/data/adb/lx04-assistant` without a backup;
- disabling ADB authentication or opening a network ADB port;
- printing the gateway key or any private config to the terminal.

## Order

1. Read the project handover notes and confirm the device is `LX04 / mi_lx04`.
2. Confirm `adb shell id` starts with `uid=0(root)`; otherwise stop.
3. Select the device by reading `ro.product.model` for every attached serial; never
   take the first device in the list. Stop if two LX04 units are attached.
4. Run the platform script with `LX04_YES=1` and without `LX04_REBOOT` first.
5. Compare every STAGED hash with the local file hash; stop on mismatch.
6. Read `client.pid`, `/api/status`, and the runtime log before claiming success.
7. Run one reboot proof with `LX04_REBOOT=1`; require a changed boot_id, uid=0 again,
   and a new client PID.
8. Record results in four grades: live pass, local check pass, simulated, pending.
   Do not merge them, and do not call an untested step complete.

## Evidence rules

- An old PID file is not proof of autostart; a new boot_id plus a ready timestamp is.
- A successful readback is not proof that every persistent setting was undone.
- A backup is not proof of unbricking.
- If a step fails, keep the log and explain the cause; never edit output to fake a PASS.

## Notes

- Device-side shell scripts must be LF; CRLF breaks `/system/bin/sh`.
- Binaries always go through `adb push`; never pipe them through `adb shell` stdin.
- Magisk `service.d` needs a complete `/data/adb/magisk` runtime; if
  `/cache/magisk.log` says `environment incomplete`, fill components from the same
  official APK before retrying.
