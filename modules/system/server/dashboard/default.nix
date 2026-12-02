{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  inherit (import ../_lib.nix) getProxyServices;
  cfg = config.server;
  dCfg = cfg.dashboard;

  hostName = config.networking.hostName;
  tailscaleFqdn =
    if cfg.tailscaleDomain != null
    then "${hostName}.${cfg.tailscaleDomain}"
    else null;

  # Only local hostnames should be mapped to 127.0.0.1 in /etc/hosts.
  # Public domains resolve via real DNS so ACME DNS-01 queries work normally.
  localBaseDomains =
    [hostName]
    ++ lib.optional (tailscaleFqdn != null) tailscaleFqdn;

  proxyServices = getProxyServices {inherit lib config;};

  allSubdomainNames = lib.unique (
    lib.flatten (
      map (
        s: let
          allSubNames = [s.subdomain] ++ (s.aliases or []);
        in
          map (sub: map (d: "${sub}.${d}") localBaseDomains) allSubNames
      )
      proxyServices
    )
  );
in {
  config = mkIf (cfg.enable && dCfg.enable) {
    # Map all local subdomains to localhost in /etc/hosts for instant local resolution
    networking.hosts."127.0.0.1" = mkIf dCfg.addHostsEntries allSubdomainNames;
  };
}
