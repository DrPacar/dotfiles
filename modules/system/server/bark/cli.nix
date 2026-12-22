{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.server;
  barkCfg = cfg.bark;
  bark = import ./_lib.nix {inherit config;};

  barkCtl = pkgs.writeShellApplication {
    name = "bark-ctl";
    runtimeInputs = with pkgs; [
      systemd
      curl
      jq
      coreutils
      gnused
      gnugrep
    ];
    runtimeEnv = {
      BARK_LOCAL_URL = "http://127.0.0.1:${toString barkCfg.port}";
      BARK_PUBLIC_URL = bark.publicUrl;
      BARK_KEYS_FILE = toString (barkCfg.bridge.deviceKeysFile or "");
      BARK_BRIDGE =
        if bark.bridgeActive
        then "1"
        else "0";
    };
    text = builtins.readFile ./scripts/bark-ctl.sh;
  };
in {
  config = lib.mkIf (cfg.enable && barkCfg.enable && barkCfg.cli.enable) {
    environment.systemPackages = [barkCtl];
  };
}
