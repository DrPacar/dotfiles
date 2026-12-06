#!/usr/bin/env bash
set -euo pipefail

NOTIFY_BIN="${NOTIFY_BIN:-}"
SMARTD_TEMP_CRIT="${SMARTD_TEMP_CRIT:-70}"

dev="${SMARTD_DEVICE:-unknown device}"
devtype="${SMARTD_DEVICETYPE:-auto}"
failtype="${SMARTD_FAILTYPE:-Alert}"
msg="${SMARTD_MESSAGE:-SMART issue detected}"

# Some drives (e.g. Samsung 980 on firmware 2B4QFXO7) briefly report a bogus
# reading equal to their own critical limit (84 C) for a single sample, which
# also raises NVMe Critical Warning bit 0x02. Re-read the temperature a few
# times; only alert if it is still at/above the critical threshold.
is_temp_alert() {
	[ "$failtype" = "Temperature" ] || [[ "$msg" == *"Critical Warning (0x02)"* ]]
}

current_temp() {
	local args=(-j -A)
	[ "$devtype" != "auto" ] && args+=(-d "$devtype")
	smartctl "${args[@]}" "$dev" 2>/dev/null | jq -r '.temperature.current // empty'
}

if is_temp_alert && [ -e "$dev" ]; then
	confirmed=1
	for _ in 1 2 3; do
		sleep 10
		temp="$(current_temp || true)"
		if [ -n "$temp" ] && [ "$temp" -lt "$SMARTD_TEMP_CRIT" ]; then
			confirmed=0
			break
		fi
	done
	if [ "$confirmed" -eq 0 ]; then
		echo "INFO: [smartd-notify] Suppressed likely bogus temperature alert for ${dev}: re-read ${temp} C < ${SMARTD_TEMP_CRIT} C (${msg})" >&2
		exit 0
	fi
fi

full_msg="Disk ${dev} (${failtype}): ${msg}"

if [ -n "$NOTIFY_BIN" ] && [ -x "$NOTIFY_BIN" ]; then
	if ! "$NOTIFY_BIN" "$full_msg" "rotating_light"; then
		echo "WARN: [smartd-notify] Notification handler '$NOTIFY_BIN' failed." >&2
	fi
fi
