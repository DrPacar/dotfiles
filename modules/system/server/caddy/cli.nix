{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server;
  cCfg = cfg.caddy;
  cd = import ./_lib.nix {inherit config lib pkgs;};

  caddyCtlPkg = pkgs.writeShellApplication {
    name = "caddy-ctl";
    runtimeInputs = with pkgs; [
      systemd
      caddy
      curl
      openssl
      gawk
      coreutils
    ];
    runtimeEnv = cd.commonEnv;
    text = builtins.readFile ./scripts/caddy-ctl.sh;
  };
in {
  config = mkIf (cfg.enable && cCfg.enable && cCfg.cli.enable) {
    environment.systemPackages = [
      caddyCtlPkg
    ];
  };
}
