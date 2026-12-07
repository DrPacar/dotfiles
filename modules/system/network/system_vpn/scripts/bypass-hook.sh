#!/usr/bin/env bash
set -uo pipefail

# =============================================================================
# System VPN: Put a bypass service's own cgroup into (or out of) the bypass set
# =============================================================================
#
# Runs privileged ("+") inside the service's cgroup:
#   add  - first ExecCondition, before the service's own ExecCondition, ExecStartPre
#          and ExecStart, so even short-lived oneshot units (nixos-upgrade) are
#          covered from their first packet. systemd's NFTSet= only fills the set
#          once a unit is active, which for a oneshot is after its work is done.
#   del  - ExecStopPost, so the set does not collect cgroups of finished runs.
#
# The set holds numeric cgroup ids. A unit's cgroup is recreated between runs
# (a oneshot's ExecStopPost already runs in a new one), so the ids added are
# recorded per unit and exactly those are removed again, also at the next start
# in case ExecStopPost never ran (e.g. the unit's own condition skipped it).
#
# Never fails the unit: exit 1-254 from an ExecCondition would skip the service,
# and without the set the traffic just stays in the tunnel (fail-closed).
# =============================================================================

: "${BYPASS_SET:?BYPASS_SET is required}"
ACTION="${1:-}"
STATE_DIR="/run/system-vpn-bypass"

cgroup=$(sed -n 's|^0::/||p' /proc/self/cgroup)
if [ -z "$cgroup" ]; then
	echo "WARN: [system-vpn-bypass-hook] Could not determine own cgroup; VPN bypass not applied." >&2
	exit 0
fi

unit=$(basename "$cgroup")
ids_file="${STATE_DIR}/${unit}.ids"

# Remove every id recorded for this unit from earlier runs
purge() {
	if [ -f "$ids_file" ]; then
		while read -r id; do
			[[ $id =~ ^[0-9]+$ ]] || continue
			nft delete element inet system-vpn "$BYPASS_SET" "{ ${id} }" 2>/dev/null || true
		done <"$ids_file"
		rm -f "$ids_file"
	fi
}

case "$ACTION" in
add)
	purge
	if nft add element inet system-vpn "$BYPASS_SET" "{ \"${cgroup}\" }"; then
		[ -d "$STATE_DIR" ] || mkdir -m 0700 "$STATE_DIR"
		stat -c %i "/sys/fs/cgroup/${cgroup}" >"$ids_file"
	else
		echo "WARN: [system-vpn-bypass-hook] Could not add ${cgroup} to the bypass set; traffic stays in the tunnel." >&2
	fi
	;;
del)
	purge
	;;
*)
	echo "Usage: system-vpn-bypass-hook add|del" >&2
	;;
esac

exit 0
