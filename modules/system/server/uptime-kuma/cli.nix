{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server;
  uCfg = cfg.uptime-kuma;
  uk = import ./_lib.nix {inherit config lib pkgs;};

  uptimeKumaCtlPkg = pkgs.writeShellApplication {
    name = "uptime-kuma-ctl";
    runtimeInputs = with pkgs; [
      systemd
      curl
      jq
      python3
      coreutils
    ];
    runtimeEnv = uk.commonEnv;
    text = builtins.readFile ./scripts/uptime-kuma-ctl.sh;
  };
in {
  config = mkIf (cfg.enable && uCfg.enable && uCfg.cli.enable) {
    environment.systemPackages = [
      uptimeKumaCtlPkg
    ];
  };
}
