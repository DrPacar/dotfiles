# Shared constants, environment variables, and derived helpers for networking.systemVPN.
# Prefixed with '_' so lib/mod.nix does not auto-import this helper directly as a NixOS module.
{
  config,
  lib,
}: let
  inherit (lib) concatStringsSep hasSuffix optional;
  cfg = config.networking.systemVPN;

  wgFwmark = "0xca6c";
  bypassFwmark = "0x5200";
  bypassGid = 5200;
  tailscaleFwmark = "0x80000/0xff0000";

  # nftables set that systemd fills with the cgroups of bypass.services (NFTSet=)
  bypassSet = "bypass_units";

  # Convert legacy iptables '+' wildcard syntax to nftables '*' syntax
  normalizeIface = lib.replaceStrings ["+"] ["*"];

  normalizeUnit = s:
    if hasSuffix ".service" s
    then s
    else "${s}.service";
  bypassUnits = map normalizeUnit cfg.bypass.services;

  # Safe fallback for string interpolation during evaluation before assertions run
  physIface =
    if cfg.physicalInterface != null
    then cfg.physicalInterface
    else "UNSPECIFIED";

  tsActive = config.services.tailscale.enable or false;
  splitDnsActive = cfg.splitDns.enable && (config.services.resolved.enable or false);
  bypassActive = cfg.bypass.enable || cfg.bypass.services != [];

  allowedInterfaces =
    ["lo" cfg.interfaceName]
    ++ optional tsActive cfg.tailscaleInterface
    ++ map normalizeIface cfg.extraTunnelInterfaces
    ++ map normalizeIface cfg.trustedInterfaces;

  boolEnv = b:
    if b
    then "1"
    else "0";

  commonEnv = {
    IFACE = cfg.interfaceName;
    PHYS_IFACE = physIface;
    WG_FWMARK = wgFwmark;
    BYPASS_MARK = bypassFwmark;
    TAILSCALE_FWMARK = tailscaleFwmark;
    BYPASS_GROUP =
      if bypassActive
      then cfg.bypass.group
      else "";
    BYPASS_UNITS = concatStringsSep " " bypassUnits;
    BYPASS_SET = bypassSet;
    SPLIT_DNS_ENABLED = boolEnv splitDnsActive;
    SPLIT_DNS_DOMAINS = concatStringsSep " " cfg.splitDns.localDomains;
    TUNNEL_RESOLVER = boolEnv cfg.splitDns.useTunnelResolver;
    TAILSCALE_ENABLED = boolEnv tsActive;
  };
in {
  inherit
    wgFwmark
    bypassFwmark
    bypassGid
    bypassSet
    bypassUnits
    normalizeIface
    physIface
    tsActive
    bypassActive
    allowedInterfaces
    commonEnv
    ;
}
