#!/usr/bin/env bash
set -euo pipefail

# =============================================================================
# System VPN: Post-Up Policy Routing & DNS Configuration
# =============================================================================
#
# Purpose:
#   1. Validates that the WireGuard interface carries the expected firewall mark.
#   2. Installs Linux policy routing rules (`ip rule`) in a fixed priority order
#      for Tailscale coexistence, split-tunnel bypass and default VPN egress.
#   3. Configures systemd-resolved: either the tunnel's resolver becomes the
#      global DNS route (~.), or the tunnel link is kept out of DNS entirely so
#      the host's own resolver (networking.nameservers) answers everything.
#
# Execution Context:
#   Invoked by systemd ExecStartPost in `wg-quick-${IFACE}.service` immediately
#   after the WireGuard interface transitions to the UP state.
#
# Policy Routing Hierarchy (IPv4 & IPv6):
#   4990: fwmark 0x80000/0xff0000 -> main     Tailscale's own outer packets go direct
#   4991: to Tailscale range      -> table 52 Tailnet peers, also for bypassed processes
#   4992: from Tailscale address  -> table 52 Replies sourced from the Tailnet address
#   5000: fwmark 0x5200           -> main     Split-tunnel bypass (group or cgroup)
#   5001: fwmark 0x5200           -> unreachable  Bypass never falls into the tunnel
#   5010: main suppress_prefixlength 0        LAN and other non-default routes
#   5020: not fwmark 0xca6c       -> 51820    Everything else into the tunnel
#   (5011 is only cleaned up: the previous layout used it.)
# =============================================================================

: "${PHYS_IFACE:?PHYS_IFACE is required}"
: "${IFACE:?IFACE is required}"
: "${WG_FWMARK:?WG_FWMARK is required}"
: "${BYPASS_MARK:?BYPASS_MARK is required}"
: "${TAILSCALE_FWMARK:?TAILSCALE_FWMARK is required}"
: "${TAILSCALE_ENABLED:?TAILSCALE_ENABLED is required}"
: "${SPLIT_DNS_ENABLED:?SPLIT_DNS_ENABLED is required}"
: "${TUNNEL_RESOLVER:?TUNNEL_RESOLVER is required}"
SPLIT_DNS_DOMAINS="${SPLIT_DNS_DOMAINS:-}"

MANAGED_PRIORITIES=(4990 4991 4992 5000 5001 5010 5011 5020)

# -----------------------------------------------------------------------------
# 1. Verify that WireGuard carries the expected kernel firewall mark
# -----------------------------------------------------------------------------
ACTUAL_FWMARK=$(wg show "$IFACE" fwmark 2>/dev/null || true)
if [ "$ACTUAL_FWMARK" != "$WG_FWMARK" ]; then
	echo "ERROR: [system-vpn-post-up] Interface '$IFACE' has fwmark '$ACTUAL_FWMARK', expected '$WG_FWMARK'." >&2
	exit 1
fi

# -----------------------------------------------------------------------------
# 2. Remove wg-quick's own rules and any rules left from an earlier start
# -----------------------------------------------------------------------------
# Only our own priorities are deleted; Tailscale's 5210+ rules stay untouched.
cleanup_family_rules() {
	local fam="$1"

	while ip "$fam" rule del not fwmark "$WG_FWMARK" lookup 51820 2>/dev/null; do :; done
	while ip "$fam" rule del table main suppress_prefixlength 0 2>/dev/null; do :; done

	for prio in "${MANAGED_PRIORITIES[@]}"; do
		while ip "$fam" rule del priority "$prio" 2>/dev/null; do :; done
	done
}

# -----------------------------------------------------------------------------
# 3. Install the policy routing rules (fail fast: a failed start is retried)
# -----------------------------------------------------------------------------
install_family_rules() {
	local fam="$1"
	local ts_net="$2"

	if [ "$TAILSCALE_ENABLED" = "1" ]; then
		ip "$fam" rule add fwmark "$TAILSCALE_FWMARK" lookup main priority 4990
		ip "$fam" rule add to "$ts_net" lookup 52 priority 4991
		ip "$fam" rule add from "$ts_net" lookup 52 priority 4992
	fi

	ip "$fam" rule add fwmark "$BYPASS_MARK" lookup main priority 5000
	ip "$fam" rule add fwmark "$BYPASS_MARK" unreachable priority 5001

	ip "$fam" rule add lookup main suppress_prefixlength 0 priority 5010

	ip "$fam" rule add not fwmark "$WG_FWMARK" lookup 51820 priority 5020
}

for fam in -4 -6; do
	if [ "$fam" = "-6" ] && [ ! -e /proc/net/if_inet6 ]; then
		continue
	fi

	cleanup_family_rules "$fam"

	if [ "$fam" = "-4" ]; then
		install_family_rules "$fam" "100.64.0.0/10"
	else
		install_family_rules "$fam" "fd7a:115c:a1e0::/48"
	fi
done

# -----------------------------------------------------------------------------
# 4. DNS routing via systemd-resolved
# -----------------------------------------------------------------------------
if [ "$SPLIT_DNS_ENABLED" = "1" ]; then
	if [ "$TUNNEL_RESOLVER" = "1" ]; then
		TUNNEL_DNS=$(resolvectl dns "$IFACE" 2>/dev/null | awk -F': ' '{print $2}' | tr -d ' ' || true)
		if [ -z "$TUNNEL_DNS" ]; then
			echo "WARN: [system-vpn-post-up] Tunnel interface '$IFACE' has no DNS servers configured! Global DNS (~.) may fail." >&2
		fi

		# The tunnel's resolver answers everything not routed elsewhere (~.)
		resolvectl domain "$IFACE" '~.'
		resolvectl default-route "$IFACE" yes
	else
		# The host's own resolver (global DNS) answers everything; the tunnel
		# link must not compete with it for queries.
		resolvectl dns "$IFACE" ''
		resolvectl domain "$IFACE" ''
		resolvectl default-route "$IFACE" no
	fi

	resolvectl default-route "$PHYS_IFACE" no

	# Route local domains (~local, ~lan, local PTR) to the physical LAN link
	if [ -n "$SPLIT_DNS_DOMAINS" ]; then
		# shellcheck disable=SC2086
		resolvectl domain "$PHYS_IFACE" $SPLIT_DNS_DOMAINS
	fi
fi
