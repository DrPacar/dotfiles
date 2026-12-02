# Shared derived configuration, auto-discovered monitors, URLs, and notification helper for server.uptime-kuma.
# Prefixed with '_' so lib/mod.nix does not auto-import this helper directly as a NixOS module.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.server;
  uCfg = cfg.uptime-kuma;
  inherit (import ../_lib.nix) mkNotifyBin getServiceMonitors;

  hostName = config.networking.hostName;
  tsEnabled = cfg.tailscale.enable or false;
  tailscaleFqdn =
    if tsEnabled && cfg.tailscaleDomain != null
    then "${hostName}.${cfg.tailscaleDomain}"
    else null;

  portSuffix =
    if (cfg.caddy.httpPort or 80) == 80
    then ""
    else ":${toString cfg.caddy.httpPort}";

  externalUrl =
    if cfg.domain != null
    then "https://${uCfg.subdomain}.${cfg.domain}"
    else if tailscaleFqdn != null
    then "http://${uCfg.subdomain}.${tailscaleFqdn}${portSuffix}"
    else "http://127.0.0.1:${toString uCfg.port}";

  localUrl = "http://127.0.0.1:${toString uCfg.port}";
  dbPath = "/var/lib/uptime-kuma/kuma.db";

  notifyBin = mkNotifyBin {
    inherit pkgs lib config;
    inherit (uCfg.notifications.watchdog) enable handler;
    name = "uptime-kuma-notify";
    title = "Uptime Kuma";
  };

  autoDiscoveredMonitors = lib.optionals uCfg.autoDiscover (getServiceMonitors {inherit lib config;});

  networkMonitors =
    lib.optionals (uCfg.defaultNetworkMonitors && uCfg.gatewayIp != null) [
      {
        name = "Gateway (Router)";
        type = "ping";
        hostname = uCfg.gatewayIp;
        interval = 30;
        retry_interval = 30;
        maxretries = 2;
        group = "Netzwerk & Infrastruktur";
      }
    ]
    ++ lib.optional uCfg.defaultNetworkMonitors {
      name = "Internet (Cloudflare)";
      type = "ping";
      hostname = "1.1.1.1";
      interval = 30;
      retry_interval = 30;
      maxretries = 2;
      group = "Netzwerk & Infrastruktur";
    };

  allMonitors = autoDiscoveredMonitors ++ networkMonitors ++ uCfg.extraMonitors;

  syncConfig = {
    cleanupUntracked = uCfg.cleanupUntrackedMonitors;
    monitors = allMonitors;
    settings = {
      keepDataPeriodDays = uCfg.retentionDays;
      primaryBaseURL = externalUrl;
      trustProxy = uCfg.trustProxy;
      checkUpdate = uCfg.checkUpdate;
    };
    notification = {
      enable = uCfg.notifications.ntfy.enable;
      name = uCfg.notifications.ntfy.name;
      ntfyTokenFile =
        if (cfg.notify.enable or false) && (cfg.notify.auth.enable or false)
        then (cfg.notify.auth.publishTokenFile or null)
        else null;
      config = {
        type = "ntfy";
        ntfyserverurl = uCfg.notifications.ntfy.serverUrl;
        ntfytopic = uCfg.notifications.ntfy.topic;
        ntfyPriority = uCfg.notifications.ntfy.priority;
        ntfyPriorityDown = uCfg.notifications.ntfy.priorityDown;
      };
      applyToAll = true;
    };
    statusPage = {
      enable = uCfg.statusPage.enable;
      slug = uCfg.statusPage.slug;
      title = uCfg.statusPage.title;
      description = uCfg.statusPage.description;
      isEntryPage = uCfg.statusPage.isEntryPage;
      groups = uCfg.statusPage.groups;
    };
  };

  commonEnv = {
    KUMA_PORT = toString uCfg.port;
    KUMA_LOCAL_URL = localUrl;
    KUMA_EXTERNAL_URL = externalUrl;
    KUMA_DB_PATH = dbPath;
    KUMA_RETENTION_DAYS = toString uCfg.retentionDays;
  };
in {
  inherit
    dbPath
    notifyBin
    syncConfig
    commonEnv
    ;
}
