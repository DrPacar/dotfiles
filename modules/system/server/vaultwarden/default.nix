{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) hasPrefix mkForce mkIf;
  cfg = config.server;
  vwCfg = cfg.vaultwarden;
  vw = import ./_lib.nix {inherit config lib pkgs;};
  inherit (import ../_lib.nix) mkWatchdogUnit;

  watchdogScript = pkgs.writeShellApplication {
    name = "vaultwarden-watchdog";
    runtimeInputs = with pkgs; [
      systemd
      curl
      coreutils
    ];
    runtimeEnv =
      vw.commonEnv
      // {
        FAILURE_THRESHOLD = toString vwCfg.watchdog.failureThreshold;
      };
    text = builtins.readFile ./scripts/watchdog.sh;
  };

  watchdogUnit = mkWatchdogUnit {
    inherit lib;
    name = "vaultwarden-watchdog";
    description = "Health check and auto-recovery for Vaultwarden";
    timerDescription = "Timer for Vaultwarden /alive health check";
    script = watchdogScript;
    interval = vwCfg.watchdog.interval;
  };
in {
  config = mkIf (cfg.enable && vwCfg.enable) {
    assertions = [
      {
        assertion = vwCfg.environmentFile == null || !(hasPrefix builtins.storeDir vwCfg.environmentFile);
        message = "server.vaultwarden: 'environmentFile' must not point to a path in the Nix store (secrets would be world-readable).";
      }
      {
        assertion = !vwCfg.backup.enable || (hasPrefix "/" vwCfg.backup.dir && !(hasPrefix vw.dataDir vwCfg.backup.dir));
        message = "server.vaultwarden: 'backup.dir' must be an absolute path outside '${vw.dataDir}'.";
      }
    ];

    services.vaultwarden = {
      enable = true;
      backupDir = mkIf vwCfg.backup.enable vwCfg.backup.dir;
      environmentFile = mkIf (vwCfg.environmentFile != null) vwCfg.environmentFile;

      config = {
        DOMAIN = vw.vaultUrl;
        ROCKET_ADDRESS = "127.0.0.1";
        ROCKET_PORT = vwCfg.port;
        IP_HEADER = "X-Real-IP";
        SIGNUPS_ALLOWED = vwCfg.signupsAllowed;
        INVITATIONS_ALLOWED = vwCfg.invitationsAllowed;
        SHOW_PASSWORD_HINT = false;
        TRASH_AUTO_DELETE_DAYS = vwCfg.trashAutoDeleteDays;
        PASSWORD_ITERATIONS = vwCfg.passwordIterations;
        EMERGENCY_ACCESS_ALLOWED = true;
        SENDS_ALLOWED = true;
        EXTENDED_LOGGING = true;
        LOG_LEVEL = "info";
      };
    };

    systemd.services = {
      vaultwarden = {
        serviceConfig = {
          MemoryHigh = "256M";
          MemoryMax = "512M";
          RestartSec = "5s";
        };
        unitConfig = {
          StartLimitIntervalSec = mkForce 0;
        };
      };

      vaultwarden-watchdog = mkIf vwCfg.watchdog.enable watchdogUnit.service;
    };

    systemd.timers = {
      backup-vaultwarden = mkIf vwCfg.backup.enable {
        timerConfig.OnCalendar = vwCfg.backup.calendar;
      };

      vaultwarden-watchdog = mkIf vwCfg.watchdog.enable watchdogUnit.timer;
    };

    server.services.vaultwarden = {
      name = "Vaultwarden";
      port = vwCfg.port;
      subdomain = vwCfg.subdomain;
      aliases = ["vaultwarden" "bitwarden"];
      proxy.enable = true;
      dashboard = {
        enable = true;
        order = 50;
        category = "Sicherheit & Passwörter";
        desc = "Ende-zu-Ende-verschlüsselter Passwort-, TOTP- und Passkey-Tresor (Bitwarden-kompatibel).";
        color = "#175ddc";
        icon = ''<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/><rect x="9" y="11" width="6" height="5" rx="1"/><path d="M10 11V9a2 2 0 1 1 4 0v2"/></svg>'';
      };
      monitors = [
        {
          name = "Vaultwarden";
          type = "http";
          path = "/alive";
          group = "Server & Cloud";
          order = 90;
        }
      ];
      check = {
        enable = vwCfg.cli.enable;
        order = 60;
        label = "vaultwarden check";
        command = ["vaultwarden-ctl" "check"];
        needsRoot = true;
      };
    };
  };
}
