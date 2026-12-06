{
  config,
  lib,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server.arr;
  inherit (import ../../_lib.nix) secretRef;

  allowedHosts = lib.concatStringsSep "," cfg.network.allowedHosts;

  mkSonarrInstance = {
    user,
    mediaDirs,
    port,
    apiKeySecret,
  }: {
    enable = true;
    inherit user;
    group = cfg.mediaGroup;
    openFirewall = false;
    inherit mediaDirs;

    settings = {
      server.bindaddress = cfg.network.bindAddress;
      server.allowedhosts = allowedHosts;
    };

    config = {
      hostConfig = {
        bindAddress = cfg.network.localAddress;
        inherit port;
        authenticationMethod = "forms";
        authenticationRequired = "disabledForLocalAddresses";
        username = cfg.adminUser;
        password = secretRef cfg.adminPasswordFile;
      };
      apiKey = secretRef apiKeySecret.path;
    };
  };
in {
  config = mkIf (cfg.enable && cfg.sonarr.enable) {
    assertions = [
      {
        assertion = config.sops.secrets ? arr_sonarr_api_key;
        message = "arr.sonarr: config.sops.secrets.arr_sonarr_api_key must be defined in your secrets file.";
      }
      {
        assertion = cfg.adminPasswordFile != null;
        message = "arr.sonarr: arr.adminPasswordFile must be set to configure Sonarr web authentication.";
      }
    ];

    nixflix = {
      sonarr = mkSonarrInstance {
        user = "sonarr";
        mediaDirs = [
          cfg.paths.tv
          cfg.paths.anime
        ];
        port = cfg.sonarr.port;
        apiKeySecret = config.sops.secrets.arr_sonarr_api_key;
      };
    };

    systemd.services.sonarr.serviceConfig = {
      MemoryHigh = "768M";
      MemoryMax = "1536M";
      Restart = "on-failure";
      RestartSec = "15s";
    };

    server.services.sonarr = {
      name = "Sonarr";
      port = cfg.sonarr.port;
      subdomain = cfg.sonarr.subdomain;
      inherit (cfg) domain;
      proxy.enable = true;
      dashboard = {
        enable = true;
        order = 110;
        category = "Serien";
        desc = "Episoden-Planung, Qualitätsprofile und automatisiertes Release-Management für TV-Serien & Anime.";
        color = "#94e2d5";
        icon = ''<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><rect x="2" y="7" width="20" height="15" rx="2" ry="2"/><polyline points="17 2 12 7 7 2"/></svg>'';
      };
      monitors = [
        {
          name = "Sonarr";
          type = "http";
          path = "/ping";
          group = "Medien & Streaming";
          order = 30;
        }
      ];
    };
  };
}
