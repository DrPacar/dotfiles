# Shared derived configuration and notification helper for server.smartd.
# Prefixed with '_' so lib/mod.nix does not auto-import this helper directly as a NixOS module.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.server;
  sCfg = cfg.smartd;
  inherit (import ../_lib.nix) mkNotifyBin;

  notifyBin = mkNotifyBin {
    inherit pkgs lib config;
    inherit (sCfg.notifications) enable handler;
    name = "smartd-notify";
    title = "Disk SMART Alert";
  };

  commonEnv = {
    SMARTD_TEMP_WARN = toString sCfg.tempInfoC;
    SMARTD_TEMP_CRIT = toString sCfg.tempCriticalC;
  };
in {
  inherit
    notifyBin
    commonEnv
    ;
}
