{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server;
  pCfg = cfg.paperless;
  pl = import ./_lib.nix {inherit config lib pkgs;};

  paperlessCtlPkg = pkgs.writeShellApplication {
    name = "paperless-ctl";
    runtimeInputs = with pkgs; [
      systemd
      curl
      coreutils
      netcat
      sqlite
      postgresql
    ];
    runtimeEnv = pl.commonEnv;
    text = builtins.readFile ./scripts/paperless-ctl.sh;
  };
in {
  config = mkIf (cfg.enable && pCfg.enable && pCfg.cli.enable) {
    environment.systemPackages = [
      paperlessCtlPkg
    ];
  };
}
