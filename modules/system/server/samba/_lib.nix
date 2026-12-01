# Shared derived configuration, environment variables, and notification helper for server.samba.
# Prefixed with '_' so lib/mod.nix does not auto-import this helper directly as a NixOS module.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.server;
  sCfg = cfg.samba;
  inherit (import ../_lib.nix) mkNotifyBin;

  externalInterfaces = lib.filter (i: i != "lo") sCfg.interfaces;
  effectiveInterfaces = lib.optionals (sCfg.interfaces != []) (lib.unique (["lo"] ++ sCfg.interfaces));
  sharePaths = lib.mapAttrsToList (_: share: toString share.path) sCfg.shares;

  notifyBin = mkNotifyBin {
    inherit pkgs lib config;
    inherit (sCfg.notifications) enable handler;
    name = "samba-notify";
    title = "Samba";
  };

  commonEnv = {
    SMB_PORT = "445";
    SMB_WSDD_ENABLED =
      if sCfg.wsdd
      then "1"
      else "0";
    SMB_NMBD_ENABLED =
      if !sCfg.disableNetbios
      then "1"
      else "0";
    SMB_MIN_PROTOCOL = sCfg.minProtocol;
    SMB_MAX_PROTOCOL = sCfg.maxProtocol;
    SMB_INTERFACES =
      if effectiveInterfaces != []
      then lib.concatStringsSep "," effectiveInterfaces
      else "all";
    SMB_SHARE_PATHS = lib.concatStringsSep ":" sharePaths;
  };
in {
  inherit
    externalInterfaces
    effectiveInterfaces
    notifyBin
    commonEnv
    ;
}
