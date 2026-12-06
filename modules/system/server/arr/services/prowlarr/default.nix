{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server.arr;
  inherit (import ../../_lib.nix) secretRef;

  prowlarrUser = "prowlarr";
  allowedHosts = lib.concatStringsSep "," cfg.network.allowedHosts;
in {
  config = mkIf (cfg.enable && cfg.prowlarr.enable) {
    assertions = [
      {
        assertion = config.sops.secrets ? arr_prowlarr_api_key;
        message = "arr.prowlarr: config.sops.secrets.arr_prowlarr_api_key must be defined in your secrets file.";
      }
      {
        assertion = cfg.adminPasswordFile != null;
        message = "arr.prowlarr: arr.adminPasswordFile must be set to configure Prowlarr web authentication.";
      }
    ];

    nixflix.prowlarr = {
      enable = true;
      user = prowlarrUser;
      group = cfg.mediaGroup;
      openFirewall = false;

      settings = {
        server.bindaddress = cfg.network.bindAddress;
        server.allowedhosts = allowedHosts;
      };

      config = {
        hostConfig = {
          bindAddress = cfg.network.localAddress;
          port = cfg.prowlarr.port;
          authenticationMethod = "forms";
          authenticationRequired = "disabledForLocalAddresses";
          username = cfg.adminUser;
          password = secretRef cfg.adminPasswordFile;
        };
        apiKey = secretRef config.sops.secrets.arr_prowlarr_api_key.path;
        indexers = cfg.prowlarr.indexers;
      };
    };

    systemd.services.prowlarr.serviceConfig = {
      MemoryHigh = "512M";
      MemoryMax = "1G";
      Restart = "on-failure";
      RestartSec = "15s";
    };

    server.services.prowlarr = {
      name = "Prowlarr";
      port = cfg.prowlarr.port;
      subdomain = cfg.prowlarr.subdomain;
      inherit (cfg) domain;
      proxy.enable = true;
      dashboard = {
        enable = true;
        order = 120;
        category = "Indexer & Tracker";
        desc = "Einheitlicher Indexer-Manager mit automatischer Synchronisation für Sonarr, Radarr und Bazarr.";
        color = "#fab387";
        icon = ''<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="12" r="10"/><path d="M12 2a14.5 14.5 0 0 0 0 20 14.5 14.5 0 0 0 0-20"/><path d="M2 12h20"/></svg>'';
      };
      monitors = [
        {
          name = "Prowlarr";
          type = "http";
          path = "/ping";
          group = "Medien & Streaming";
          order = 50;
        }
      ];
    };
  };
}
