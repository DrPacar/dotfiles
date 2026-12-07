#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# System VPN: Restore bypass cgroups after nftables (re)loads
# =============================================================================
#
# Every bypass service adds its own cgroup to the nftables set when it starts
# (system-vpn-bypass-hook). Loading the ruleset again (boot order, deploys)
# recreates the table with an empty set, so services that were already running
# would silently lose their bypass. This puts them back.
#
# Execution Context:
#   system-vpn-bypass-sync.service, started and reloaded together with
#   nftables.service.
# =============================================================================

: "${BYPASS_SET:?BYPASS_SET is required}"
BYPASS_UNITS="${BYPASS_UNITS:-}"

status=0
for unit in $BYPASS_UNITS; do
	cgroup=$(systemctl show --property ControlGroup --value "$unit" 2>/dev/null || true)
	# Not running: its start hook adds it on the next start
	if [ -z "$cgroup" ] || [ ! -d "/sys/fs/cgroup${cgroup}" ]; then
		continue
	fi

	if nft add element inet system-vpn "$BYPASS_SET" "{ \"${cgroup#/}\" }"; then
		echo "Restored bypass for $unit (${cgroup})"
	elif [ ! -d "/sys/fs/cgroup${cgroup}" ]; then
		# Stopped in the meantime; nothing to restore
		continue
	else
		echo "ERROR: [system-vpn-bypass-sync] Could not add $unit (${cgroup}) to the bypass set." >&2
		status=1
	fi
done

exit "$status"
