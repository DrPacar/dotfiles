{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf;
  cfg = config.server;
  arrCfg = cfg.arr or {};

  # External non-server modules (systemVPN, backup, network shares) are appended here when
  # enabled so they never have to assume server.checks options exist on client hosts.
  extraChecks =
    lib.optional ((config.networking.systemVPN.enable or false) && (config.networking.systemVPN.cli.enable or true)) {
      label = "system-vpn check";
      order = 10;
      command = ["system-vpn" "check"];
      needsRoot = true;
      requireRoot = true;
    }
    ++ lib.optional ((config.backup.enable or false) && (config.backup.cli.enable or true)) {
      label = "backup check";
      order = 900;
      command = ["backup" "health"];
      needsRoot = false;
      requireRoot = false;
    }
    ++ lib.optional ((config.networking.shares.enable or false) && (config.networking.shares.cli.enable or true)) {
      label = "shares check";
      order = 910;
      command = ["shares" "check"];
      needsRoot = false;
      requireRoot = false;
    };

  registeredChecks =
    builtins.filter (c: c.enable && c.command != []) (builtins.attrValues (cfg.checks or {}))
    ++ extraChecks;

  sortedChecks =
    lib.sort (
      a: b:
        if a.order != b.order
        then a.order < b.order
        else a.label < b.label
    )
    registeredChecks;

  checksRunnerFile = pkgs.writeText "server-checks-runner.sh" (
    lib.concatMapStringsSep "\n" (c: ''
      run_registered_check ${lib.escapeShellArg c.label} ${
        if c.needsRoot
        then "1"
        else "0"
      } ${
        if c.requireRoot
        then "1"
        else "0"
      } ${lib.escapeShellArgs c.command}
    '')
    sortedChecks
  );

  checkStoragePaths = lib.unique (
    ["/"]
    ++ lib.optionals (arrCfg.enable or false) [arrCfg.dataDir]
  );

  serverCheckCli = pkgs.writeShellApplication {
    name = "server-check";
    runtimeInputs = with pkgs; [
      systemd
      coreutils
      gawk
    ];
    runtimeEnv = {
      SERVER_CHECKS_FILE = "${checksRunnerFile}";
      CHECK_STORAGE_PATHS = lib.concatStringsSep " " checkStoragePaths;
    };
    text = builtins.readFile ./scripts/server-check.sh;
  };
in {
  config = mkIf (cfg.enable && cfg.cli.enable) {
    environment.systemPackages = [
      serverCheckCli
    ];
  };
}
