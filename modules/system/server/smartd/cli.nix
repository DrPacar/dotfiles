{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server;
  sCfg = cfg.smartd;
  sd = import ./_lib.nix {inherit config lib pkgs;};

  smartdCtlPkg = pkgs.writeShellApplication {
    name = "smartd-ctl";
    runtimeInputs = with pkgs; [
      systemd
      smartmontools
      util-linux
      gawk
      gnugrep
      coreutils
    ];
    runtimeEnv = sd.commonEnv;
    text = builtins.readFile ./scripts/smartd-ctl.sh;
  };
in {
  config = mkIf (cfg.enable && sCfg.enable && sCfg.cli.enable) {
    environment.systemPackages = [
      smartdCtlPkg
    ];
  };
}
