{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server;
  arrCfg = cfg.arr or {};

  serverCheckCli = pkgs.writeShellApplication {
    name = "server-check";
    runtimeInputs = with pkgs; [
      systemd
      curl
      coreutils
      gawk
      gnugrep
    ];
    runtimeEnv = {
      HAS_SYSTEM_VPN =
        if ((config.networking.systemVPN.enable or false) && (config.networking.systemVPN.cli.enable or true))
        then "1"
        else "0";
      HAS_ARR_VPN =
        if ((arrCfg.enable or false) && (arrCfg.vpn.enable or false))
        then "1"
        else "0";
      HAS_ARR_QBIT =
        if ((arrCfg.enable or false) && (arrCfg.qbittorrent.enable or false))
        then "1"
        else "0";
      HAS_ARR_SERVICES =
        if ((arrCfg.enable or false) && (arrCfg.cli.enable or true))
        then "1"
        else "0";
      HAS_ADGUARD =
        if (cfg.adguard.enable or false)
        then "1"
        else "0";
      HAS_VAULTWARDEN =
        if ((cfg.vaultwarden.enable or false) && (cfg.vaultwarden.cli.enable or true))
        then "1"
        else "0";
      HAS_NOTIFY =
        if ((cfg.notify.enable or false) && (cfg.notify.cli.enable or true))
        then "1"
        else "0";
      HAS_BESZEL =
        if ((cfg.beszel.enable or false) && (cfg.beszel.cli.enable or true))
        then "1"
        else "0";
      HAS_PAPERLESS =
        if ((cfg.paperless.enable or false) && (cfg.paperless.cli.enable or true))
        then "1"
        else "0";
      HAS_IMMICH =
        if ((cfg.immich.enable or false) && (cfg.immich.cli.enable or true))
        then "1"
        else "0";
      HAS_POSTGRES =
        if ((cfg.postgresql.enable or false) && (cfg.postgresql.cli.enable or true))
        then "1"
        else "0";
      HAS_SAMBA =
        if ((cfg.samba.enable or false) && (cfg.samba.cli.enable or true))
        then "1"
        else "0";
      HAS_UPTIME_KUMA =
        if ((cfg.uptime-kuma.enable or false) && (cfg.uptime-kuma.cli.enable or true))
        then "1"
        else "0";
      HAS_CADDY =
        if ((cfg.caddy.enable or false) && (cfg.caddy.cli.enable or true))
        then "1"
        else "0";
      HAS_DASHBOARD =
        if (cfg.dashboard.enable or false)
        then "1"
        else "0";
      HAS_SMARTD =
        if ((cfg.smartd.enable or false) && (cfg.smartd.cli.enable or true))
        then "1"
        else "0";
      HAS_BACKUP =
        if ((config.backup.enable or false) && (config.backup.cli.enable or true))
        then "1"
        else "0";
      DASHBOARD_API_PORT = toString (cfg.dashboard.apiPort or 9095);
      HAS_SHARES =
        if ((config.networking.shares.enable or false) && (config.networking.shares.cli.enable or true))
        then "1"
        else "0";
      CHECK_STORAGE_PATHS =
        if (arrCfg.enable or false)
        then "/ ${arrCfg.dataDir}"
        else "/";
    };
    text = builtins.readFile ./scripts/server-check.sh;
  };
in {
  config = mkIf (cfg.enable && cfg.cli.enable) {
    environment.systemPackages = [
      serverCheckCli
    ];
  };
}
