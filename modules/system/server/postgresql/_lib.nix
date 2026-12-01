# Shared derived configuration, environment variables, and notification helper for server.postgresql.
# Prefixed with '_' so lib/mod.nix does not auto-import this helper directly as a NixOS module.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.server;
  pCfg = cfg.postgresql;
  inherit (import ../_lib.nix) mkNotifyBin;

  notifyBin = mkNotifyBin {
    inherit pkgs lib config;
    inherit (pCfg.notifications) enable handler;
    name = "postgres-notify";
    title = "PostgreSQL";
  };

  commonEnv = {
    PG_PORT = toString pCfg.port;
    PG_SOCKET_DIR = "/run/postgresql";
    PG_HOST_NAME = config.networking.hostName;
  };
in {
  inherit
    notifyBin
    commonEnv
    ;
}
