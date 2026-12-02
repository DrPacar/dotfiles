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
  arrCfg = cfg.arr or {};
  arrEnabled = arrCfg.enable or false;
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

  autoDiscoveredMonitors = lib.optionals uCfg.autoDiscover (
    # Arr Stack (Medien)
    lib.optional (arrEnabled && (arrCfg.jellyfin.enable or false)) {
      name = "Jellyfin";
      type = "http";
      url = "http://127.0.0.1:${toString arrCfg.jellyfin.port}/health";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Medien & Streaming";
    }
    ++ lib.optional (arrEnabled && (arrCfg.seerr.enable or false)) {
      name = "Jellyseerr";
      type = "http";
      url = "http://127.0.0.1:${toString arrCfg.seerr.port}/api/v1/status";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Medien & Streaming";
    }
    ++ lib.optional (arrEnabled && (arrCfg.sonarr.enable or false)) {
      name = "Sonarr";
      type = "http";
      url = "http://127.0.0.1:${toString arrCfg.sonarr.port}/ping";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Medien & Streaming";
    }
    ++ lib.optional (arrEnabled && (arrCfg.radarr.enable or false)) {
      name = "Radarr";
      type = "http";
      url = "http://127.0.0.1:${toString arrCfg.radarr.port}/ping";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Medien & Streaming";
    }
    ++ lib.optional (arrEnabled && (arrCfg.prowlarr.enable or false)) {
      name = "Prowlarr";
      type = "http";
      url = "http://127.0.0.1:${toString arrCfg.prowlarr.port}/ping";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Medien & Streaming";
    }
    ++ lib.optional (arrEnabled && (arrCfg.bazarr.enable or false)) {
      name = "Bazarr";
      type = "http";
      url = "http://127.0.0.1:${toString arrCfg.bazarr.port}/ping";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Medien & Streaming";
    }
    ++ lib.optional (arrEnabled && (arrCfg.qbittorrent.enable or false)) {
      name = "qBittorrent";
      type = "http";
      url = "http://127.0.0.1:${toString arrCfg.qbittorrent.webuiPort}/";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Medien & Streaming";
    }
    ++ lib.optional (arrEnabled && (arrCfg.flaresolverr.enable or false)) {
      name = "FlareSolverr";
      type = "http";
      url = "http://127.0.0.1:${toString arrCfg.flaresolverr.port}/";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Medien & Streaming";
    }
    # Central Server Services
    ++ lib.optional (cfg.vaultwarden.enable or false) {
      name = "Vaultwarden";
      type = "http";
      url = "http://127.0.0.1:${toString cfg.vaultwarden.port}/alive";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Server & Cloud";
    }
    ++ lib.optional (cfg.immich.enable or false) {
      name = "Immich";
      type = "http";
      url = "http://127.0.0.1:${toString cfg.immich.port}/api/server/ping";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Server & Cloud";
    }
    ++ lib.optional (cfg.paperless.enable or false) {
      name = "Paperless-ngx";
      type = "http";
      url = "http://127.0.0.1:${toString cfg.paperless.port}/";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Server & Cloud";
    }
    ++ lib.optional (cfg.beszel.enable or false) {
      name = "Beszel";
      type = "http";
      url = "http://127.0.0.1:${toString cfg.beszel.port}/api/health";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Server & Cloud";
    }
    ++ lib.optional (cfg.notify.enable or false) {
      name = "Ntfy";
      type = "http";
      url = "http://127.0.0.1:${toString cfg.notify.port}/v1/health";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Server & Cloud";
    }
    ++ lib.optional (cfg.postgresql.enable or false) {
      name = "PostgreSQL";
      type = "port";
      hostname = "127.0.0.1";
      port = cfg.postgresql.port;
      interval = 60;
      retry_interval = 30;
      maxretries = 2;
      group = "Netzwerk & Infrastruktur";
    }
    ++ lib.optional (cfg.samba.enable or false) {
      name = "Samba SMB";
      type = "port";
      hostname = "127.0.0.1";
      port = 445;
      interval = 60;
      retry_interval = 30;
      maxretries = 2;
      group = "Netzwerk & Infrastruktur";
    }
    ++ lib.optional (cfg.adguard.enable or false) {
      name = "AdGuard Home";
      type = "http";
      url = "http://127.0.0.1:${toString cfg.adguard.port}/";
      interval = 60;
      retry_interval = 60;
      maxretries = 2;
      group = "Netzwerk & Infrastruktur";
    }
    ++ lib.optional (cfg.adguard.enable or false) {
      name = "AdGuard DNS";
      type = "dns";
      hostname = "google.com";
      dns_resolve_server = "127.0.0.1";
      dns_resolve_type = "A";
      interval = 30;
      retry_interval = 30;
      maxretries = 2;
      group = "Netzwerk & Infrastruktur";
    }
  );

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
