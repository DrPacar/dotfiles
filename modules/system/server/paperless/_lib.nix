# Shared derived configuration, hosts/origins, DB selection, and notification helper for server.paperless.
# Prefixed with '_' so lib/mod.nix does not auto-import this helper directly as a NixOS module.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.server;
  pCfg = cfg.paperless;
  inherit (import ../_lib.nix) mkNotifyBin;

  hostName = config.networking.hostName;
  tsEnabled = cfg.tailscale.enable or false;
  tailscaleFqdn =
    if tsEnabled && cfg.tailscaleDomain != null
    then "${hostName}.${cfg.tailscaleDomain}"
    else null;

  portSuffix =
    if (cfg.dashboard.port or 80) == 80
    then ""
    else ":${toString cfg.dashboard.port}";

  externalUrl =
    if cfg.domain != null
    then "https://${pCfg.subdomain}.${cfg.domain}"
    else if tailscaleFqdn != null
    then "http://${pCfg.subdomain}.${tailscaleFqdn}${portSuffix}"
    else "http://127.0.0.1:${toString pCfg.port}";

  allSubdomains = lib.unique ([pCfg.subdomain] ++ pCfg.aliases);

  plainDomainSuffixes =
    [
      hostName
      "${hostName}.local"
    ]
    ++ lib.optional (tailscaleFqdn != null) tailscaleFqdn;

  publicSubdomainHosts = lib.optionals (cfg.domain != null) (
    map (sub: "${sub}.${cfg.domain}") allSubdomains
  );

  plainSubdomainHosts = lib.flatten (
    map (sub: map (suffix: "${sub}.${suffix}") plainDomainSuffixes) allSubdomains
  );

  allowedHostsList = lib.unique (
    publicSubdomainHosts
    ++ plainSubdomainHosts
    ++ pCfg.extraHosts
    ++ [
      "127.0.0.1"
      "localhost"
      hostName
    ]
  );

  csrfTrustedOriginsList = lib.unique (
    (map (h: "https://${h}") publicSubdomainHosts)
    ++ (map (h: "http://${h}${portSuffix}") plainSubdomainHosts)
    ++ (map (h: "http://${h}:${toString pCfg.port}") ["127.0.0.1" "localhost" hostName])
    ++ [
      "http://127.0.0.1"
      "http://localhost"
    ]
  );

  usePostgres = pCfg.database.engine == "postgresql";

  localUrl = "http://127.0.0.1:${toString pCfg.port}";

  notifyBin = mkNotifyBin {
    inherit pkgs lib config;
    inherit (pCfg.notifications) enable handler;
    name = "paperless-notify";
    title = "Paperless";
  };

  tikaHost = config.services.tika.listenAddress or "127.0.0.1";
  tikaPort = config.services.tika.port or 9998;
  gotenbergHost = config.services.gotenberg.bindIP or "127.0.0.1";
  gotenbergPort = config.services.gotenberg.port or 3000;

  commonEnv = {
    PAPERLESS_PORT = toString pCfg.port;
    PAPERLESS_LOCAL_URL = localUrl;
    PAPERLESS_EXTERNAL_URL = externalUrl;
    PAPERLESS_DATA_DIR = toString pCfg.dataDir;
    PAPERLESS_MEDIA_DIR = toString pCfg.mediaDir;
    PAPERLESS_CONSUME_DIR = toString pCfg.consumptionDir;
    PAPERLESS_EXPORT_DIR = toString pCfg.exporter.directory;
    PAPERLESS_EXPORTER_ENABLED =
      if pCfg.exporter.enable
      then "1"
      else "0";
    PAPERLESS_USE_POSTGRES =
      if usePostgres
      then "1"
      else "0";
    PAPERLESS_OFFICE_ENABLED =
      if pCfg.officeSupport.enable
      then "1"
      else "0";
    PAPERLESS_TIKA_URL = "http://${tikaHost}:${toString tikaPort}";
    PAPERLESS_GOTENBERG_URL = "http://${gotenbergHost}:${toString gotenbergPort}";
    PAPERLESS_HOST_NAME = hostName;
  };
in {
  inherit
    externalUrl
    localUrl
    allowedHostsList
    csrfTrustedOriginsList
    usePostgres
    notifyBin
    tikaHost
    tikaPort
    gotenbergHost
    gotenbergPort
    commonEnv
    ;
}
