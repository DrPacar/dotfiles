# Shared derived configuration, URLs, hardware flags, and notification helper for server.immich.
# Prefixed with '_' so lib/mod.nix does not auto-import this helper directly as a NixOS module.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.server;
  iCfg = cfg.immich;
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
    then "https://${iCfg.subdomain}.${cfg.domain}"
    else if tailscaleFqdn != null
    then "http://${iCfg.subdomain}.${tailscaleFqdn}${portSuffix}"
    else "http://127.0.0.1:${toString iCfg.port}";

  localUrl = "http://127.0.0.1:${toString iCfg.port}";
  mlUrl = "http://127.0.0.1:${toString iCfg.machineLearning.port}";

  hwAccelActive =
    iCfg.hardwareAcceleration
    && iCfg.accelBackend != "disabled"
    && iCfg.accelerationDevice != null;

  notifyBin = mkNotifyBin {
    inherit pkgs lib config;
    inherit (iCfg.notifications) enable handler;
    name = "immich-notify";
    title = "Immich";
  };

  commonEnv = {
    IMMICH_PORT = toString iCfg.port;
    IMMICH_ML_PORT = toString iCfg.machineLearning.port;
    IMMICH_LOCAL_URL = localUrl;
    IMMICH_ML_URL = mlUrl;
    IMMICH_EXTERNAL_URL = externalUrl;
    IMMICH_MEDIA_DIR = toString iCfg.mediaLocation;
    IMMICH_ML_ENABLED =
      if iCfg.machineLearning.enable
      then "1"
      else "0";
    IMMICH_HW_ACCEL_BACKEND =
      if hwAccelActive
      then iCfg.accelBackend
      else "disabled";
    IMMICH_STORAGE_TEMPLATE =
      if iCfg.storageTemplate.enable
      then "enabled"
      else "disabled";
    IMMICH_HOST_NAME = hostName;
  };
in {
  inherit
    externalUrl
    localUrl
    mlUrl
    hwAccelActive
    notifyBin
    commonEnv
    ;
}
