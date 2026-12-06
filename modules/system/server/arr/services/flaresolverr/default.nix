{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server.arr;
in {
  config = mkIf (cfg.enable && cfg.flaresolverr.enable) {
    nixflix.flaresolverr = {
      enable = true;
      port = cfg.flaresolverr.port;
    };

    systemd.services.flaresolverr = {
      environment = {
        HOST = cfg.flaresolverr.host;
        PORT = toString cfg.flaresolverr.port;
        TZ =
          if (config.time.timeZone or null) != null
          then config.time.timeZone
          else "UTC";
        LOG_LEVEL = "info";
        LOG_HTML = "false";
        CAPTCHA_SOLVER = "none";
        DISABLE_MEDIA =
          if cfg.flaresolverr.disableMedia
          then "true"
          else "false";
      };

      serviceConfig = {
        MemoryHigh = cfg.flaresolverr.memoryHigh;
        MemoryMax = cfg.flaresolverr.memoryMax;
        Restart = "always";
        RestartSec = 5;
      };
    };

    server.services.flaresolverr = {
      name = "FlareSolverr";
      port = cfg.flaresolverr.port;
      subdomain = cfg.flaresolverr.subdomain;
      inherit (cfg) domain;
      proxy.enable = cfg.flaresolverr.expose;
      dashboard = {
        enable = cfg.flaresolverr.expose;
        order = 150;
        category = "Indexer Proxy";
        desc = "Headless-Browser-Proxy zur automatischen Auflösung von Anti-Bot- & Challenge-Sperren für Prowlarr.";
        color = "#f2cdcd";
        icon = ''<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/></svg>'';
      };
      monitors = [
        {
          name = "FlareSolverr";
          type = "http";
          path = "/";
          group = "Medien & Streaming";
          order = 80;
        }
      ];
    };
  };
}
