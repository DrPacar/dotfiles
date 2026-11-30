{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server;
  iCfg = cfg.immich;
  im = import ./_lib.nix {inherit config lib pkgs;};

  immichCtlPkg = pkgs.writeShellApplication {
    name = "immich-ctl";
    runtimeInputs = with pkgs; [
      systemd
      curl
      coreutils
      postgresql
      jq
    ];
    runtimeEnv = im.commonEnv;
    text = builtins.readFile ./scripts/immich-ctl.sh;
  };
in {
  config = mkIf (cfg.enable && iCfg.enable && iCfg.cli.enable) {
    environment.systemPackages = [
      immichCtlPkg
    ];
  };
}
