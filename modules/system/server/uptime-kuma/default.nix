{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server;
  uCfg = cfg.uptime-kuma;
  uk = import ./_lib.nix {inherit config lib pkgs;};
  inherit (import ../_lib.nix) mkHardenedServiceConfig mkResourceServiceConfig;

  syncConfigFile = pkgs.writeText "uptime-kuma-sync-config.json" (builtins.toJSON uk.syncConfig);
in {
  config = mkIf (cfg.enable && uCfg.enable) {
    sops.secrets.ntfy_publish_token = mkIf (uCfg.notifications.ntfy.enable && (cfg.notify.enable or false) && (cfg.notify.auth.enable or false) && (cfg.notify.auth.manageSecret or true)) {
      restartUnits = ["uptime-kuma-sync.service"];
    };

    services.uptime-kuma = {
      enable = true;
      settings =
        {
          PORT = toString uCfg.port;
          HOST = "127.0.0.1";
        }
        // lib.optionalAttrs uCfg.resources.enable {
          NODE_OPTIONS = "--max-old-space-size=${toString uCfg.resources.nodeMaxOldSpaceMb}";
        };
    };

    systemd.services = lib.mkMerge [
      {
        uptime-kuma.serviceConfig = lib.mkMerge [
          (mkResourceServiceConfig lib uCfg.resources)
          {
            # "started" only after exec(), i.e. once the DynamicUser StateDirectory
            # exists; the sandboxed sync (ordered after) needs it for ReadWritePaths.
            Type = lib.mkForce "exec";
          }
        ];
      }
      (mkIf uCfg.sync.enable {
        uptime-kuma-sync = {
          description = "Synchronize declarative configuration into Uptime Kuma";
          after = ["uptime-kuma.service"];
          wants = ["uptime-kuma.service"];
          wantedBy = ["multi-user.target"];
          restartTriggers = [syncConfigFile ./scripts/sync.py];

          serviceConfig =
            {
              Type = "oneshot";
              RemainAfterExit = true;
              ExecStart = "${pkgs.python3}/bin/python3 ${./scripts/sync.py} --db ${uk.dbPath} --config ${syncConfigFile}";
            }
            // mkHardenedServiceConfig {
              inherit lib;
              network = false;
              # Root edits the DynamicUser-owned SQLite DB, then try-restarts the service
              writablePaths = ["/var/lib/private/uptime-kuma"];
              capabilities = ["CAP_CHOWN" "CAP_DAC_OVERRIDE" "CAP_DAC_READ_SEARCH" "CAP_FOWNER"];
            };
        };
      })
    ];

    server.backup.sqlite = [
      {
        path = "/var/lib/private/uptime-kuma/kuma.db";
        destName = "uptime-kuma.sqlite3";
      }
    ];

    server.services.uptime-kuma = {
      name = "Uptime Kuma";
      port = uCfg.port;
      subdomain = uCfg.subdomain;
      aliases = ["status"];
      proxy.enable = true;
      dashboard = {
        enable = true;
        order = 10;
        category = "Monitoring & Status";
        desc = "Echtzeit-Verfügbarkeitsmonitoring mit automatischen Ntfy-Alarmen und zentraler Status-Seite.";
        color = "#5cdb95";
        icon = ''<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><polyline points="22 12 18 12 15 21 9 3 6 12 2 12"/></svg>'';
      };
      check = {
        enable = uCfg.cli.enable;
        order = 130;
        label = "uptime-kuma check";
        command = ["uptime-kuma-ctl" "check"];
      };
      health = {
        units = lib.optional uCfg.watchdog.enable "uptime-kuma.service";
        notifyUnits = lib.optional uCfg.sync.enable "uptime-kuma-sync.service";
        inherit (uCfg.watchdog) failureThreshold startGraceSec;
        notifyBin = uk.notifyBin;
        probes = [
          {
            name = "Web API";
            url = "http://127.0.0.1:${toString uCfg.port}/api/entry-page";
            expectBody = "\"type\"";
          }
        ];
      };
    };
  };
}
