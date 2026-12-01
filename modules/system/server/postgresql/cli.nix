{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server;
  pCfg = cfg.postgresql;
  pg = import ./_lib.nix {inherit config lib pkgs;};

  postgresCtlPkg = pkgs.writeShellApplication {
    name = "postgres-ctl";
    runtimeInputs = with pkgs; [
      systemd
      postgresql
      coreutils
      util-linux
      gawk
    ];
    runtimeEnv = pg.commonEnv;
    text = builtins.readFile ./scripts/postgres-ctl.sh;
  };
in {
  config = mkIf (cfg.enable && pCfg.enable && pCfg.cli.enable) {
    environment.systemPackages = [
      postgresCtlPkg
    ];
  };
}
