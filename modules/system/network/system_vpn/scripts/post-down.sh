#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# System VPN: Post-Down Policy Routing Cleanup & Teardown
# =============================================================================
#
# Purpose:
#   1. Removes the policy routing rules installed by post-up (our priorities only,
#      Tailscale's 5210+ rules stay) and flushes the tunnel routing table 51820.
#   2. Keeps DefaultRoute=no on the physical interface so DNS fails closed
#      instead of falling back to the router while the tunnel is down.
#
#   With the rules gone, traffic would follow the main table to the physical
#   gateway; the nftables killswitch rejects it, which is what keeps a stopped
#   tunnel fail-closed.
#
# Execution Context:
#   Invoked by systemd ExecStopPost in the wg-quick service when stopped or restarted.
# =============================================================================

: "${PHYS_IFACE:?PHYS_IFACE is required}"
SPLIT_DNS_ENABLED="${SPLIT_DNS_ENABLED:-0}"

MANAGED_PRIORITIES=(4990 4991 4992 5000 5001 5010 5011 5020)

for fam in -4 -6; do
	if [ "$fam" = "-6" ] && [ ! -e /proc/net/if_inet6 ]; then
		continue
	fi

	for prio in "${MANAGED_PRIORITIES[@]}"; do
		while ip "$fam" rule del priority "$prio" 2>/dev/null; do :; done
	done

	ip "$fam" route flush table 51820 2>/dev/null || true
done

if [ "$SPLIT_DNS_ENABLED" = "1" ] && command -v resolvectl >/dev/null 2>&1; then
	resolvectl default-route "$PHYS_IFACE" no 2>/dev/null || true
fi
