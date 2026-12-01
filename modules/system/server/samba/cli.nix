{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server;
  sCfg = cfg.samba;
  sb = import ./_lib.nix {inherit config lib pkgs;};

  sambaCtlPkg = pkgs.writeShellApplication {
    name = "samba-ctl";
    runtimeInputs = with pkgs; [
      systemd
      samba
      iproute2
      gawk
      coreutils
    ];
    runtimeEnv = sb.commonEnv;
    text = builtins.readFile ./scripts/samba-ctl.sh;
  };
in {
  config = mkIf (cfg.enable && sCfg.enable && sCfg.cli.enable) {
    environment.systemPackages = [
      sambaCtlPkg
    ];
  };
}
