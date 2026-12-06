{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server.arr;
  inherit (import ../../_lib.nix) secretRef;

  radarrUser = "radarr";
  allowedHosts = lib.concatStringsSep "," cfg.network.allowedHosts;
in {
  config = mkIf (cfg.enable && cfg.radarr.enable) {
    assertions = [
      {
        assertion = config.sops.secrets ? arr_radarr_api_key;
        message = "arr.radarr: config.sops.secrets.arr_radarr_api_key must be defined in your secrets file.";
      }
      {
        assertion = cfg.adminPasswordFile != null;
        message = "arr.radarr: arr.adminPasswordFile must be set to configure Radarr web authentication.";
      }
    ];

    nixflix.radarr = {
      enable = true;
      user = radarrUser;
      group = cfg.mediaGroup;
      openFirewall = false;
      mediaDirs = [cfg.paths.movies];

      settings = {
        server.bindaddress = cfg.network.bindAddress;
        server.allowedhosts = allowedHosts;
      };

      config = {
        hostConfig = {
          bindAddress = cfg.network.localAddress;
          port = cfg.radarr.port;
          authenticationMethod = "forms";
          authenticationRequired = "disabledForLocalAddresses";
          username = cfg.adminUser;
          password = secretRef cfg.adminPasswordFile;
        };
        apiKey = secretRef config.sops.secrets.arr_radarr_api_key.path;
      };
    };

    systemd.services.radarr.serviceConfig = {
      MemoryHigh = "768M";
      MemoryMax = "1536M";
      Restart = "on-failure";
      RestartSec = "15s";
    };

    server.services.radarr = {
      name = "Radarr";
      port = cfg.radarr.port;
      subdomain = cfg.radarr.subdomain;
      inherit (cfg) domain;
      proxy.enable = true;
      dashboard = {
        enable = true;
        order = 100;
        category = "Filme";
        desc = "Automatisiertes Release-Tracking, Qualitätsprofile und Sammlungsverwaltung für Spielfilme.";
        color = "#f9e2af";
        icon = ''<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="2" y="2" width="20" height="20" rx="2.18" ry="2.18"/><line x1="7" y1="2" x2="7" y2="22"/><line x1="17" y1="2" x2="17" y2="22"/><line x1="2" y1="12" x2="22" y2="12"/><line x1="2" y1="7" x2="7" y2="7"/><line x1="2" y1="17" x2="7" y2="17"/><line x1="17" y1="17" x2="22" y2="17"/><line x1="17" y1="7" x2="22" y2="7"/></svg>'';
      };
      monitors = [
        {
          name = "Radarr";
          type = "http";
          path = "/ping";
          group = "Medien & Streaming";
          order = 40;
        }
      ];
    };
  };
}
