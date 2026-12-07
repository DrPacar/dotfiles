# Pull-based deployment: the server switches to the CI-tested deploy branch on its own.
#
# CI fast-forwards the deploy branch after every green run on main. A timer polls the
# branch head with `git ls-remote` (cheap) and only runs nixos-rebuild when it moved,
# so the full system is not re-evaluated every few minutes.
{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkIf mkOption types;
  inherit (import ./_lib.nix) mkNotificationOptions mkNotifyBin;
  cfg = config.server;
  dCfg = cfg.autoDeploy;

  host = config.networking.hostName;
  stateDir = "/var/lib/auto-deploy";
  repoUrl = "https://github.com/${dCfg.repo}.git";

  notifyBin = mkNotifyBin {
    inherit pkgs lib config;
    inherit (dCfg.notifications) enable handler;
    name = "auto-deploy-notify";
    title = "Auto-deploy";
  };

  # ExecCondition: exit 0 runs the upgrade, exit 1 skips it without marking the unit failed.
  checkForNewCommit = pkgs.writeShellScript "auto-deploy-check" ''
    set -u
    remote="$(${pkgs.gitMinimal}/bin/git ls-remote ${repoUrl} refs/heads/${dCfg.branch} | ${pkgs.coreutils}/bin/cut -f1)" || true
    if [ -z "$remote" ]; then
      echo "Could not read ${dCfg.branch} from ${repoUrl}, skipping this run."
      exit 1
    fi

    deployed="$(${pkgs.coreutils}/bin/cat ${stateDir}/deployed 2>/dev/null || true)"
    failed="$(${pkgs.coreutils}/bin/cat ${stateDir}/failed 2>/dev/null || true)"
    if [ "$remote" = "$deployed" ]; then
      exit 1
    fi
    # A commit that failed once is not retried; the next commit on the branch is
    if [ "$remote" = "$failed" ]; then
      exit 1
    fi

    echo "$remote" >${stateDir}/pending
    echo "${dCfg.branch} moved to $remote (deployed: ''${deployed:-none}), switching."
  '';

  recordDeployment = pkgs.writeShellScript "auto-deploy-record" ''
    set -euo pipefail
    rev="$(${pkgs.coreutils}/bin/cat ${stateDir}/pending)"
    ${pkgs.coreutils}/bin/mv ${stateDir}/pending ${stateDir}/deployed
    ${pkgs.coreutils}/bin/rm -f ${stateDir}/failed
    ${lib.optionalString (notifyBin != "") ''
      ${notifyBin} "${host}: deployed ''${rev:0:7}" "rocket" || true
    ''}
  '';
in {
  options.server.autoDeploy = {
    enable = mkOption {
      type = types.bool;
      default = false;
      description = "Switch automatically to the CI-tested deploy branch whenever it moves.";
    };

    repo = mkOption {
      type = types.str;
      default = "DrPacar/dotfiles";
      description = "GitHub repository (owner/name) holding this flake.";
    };

    branch = mkOption {
      type = types.str;
      default = "deploy";
      description = "Branch that CI advances after green runs; only this branch is deployed.";
    };

    interval = mkOption {
      type = types.str;
      default = "*:0/15";
      description = "systemd calendar expression for how often the branch head is checked.";
    };

    notifications = mkNotificationOptions {
      inherit lib config;
      serviceName = "Auto-deploy";
    };
  };

  config = mkIf (cfg.enable && dCfg.enable) {
    system.autoUpgrade = {
      enable = true;
      # nixos-rebuild picks the nixosConfiguration named after the hostname
      flake = "github:${dCfg.repo}/${dCfg.branch}";
      operation = "switch";
      # The lock file is updated by the weekly update PR, never on the server
      upgrade = false;
      allowReboot = false;
      dates = dCfg.interval;
      randomizedDelaySec = "1min";
    };

    systemd.services.nixos-upgrade = {
      serviceConfig = {
        StateDirectory = "auto-deploy";
        StateDirectoryMode = "0700";
        ExecCondition = checkForNewCommit;
        ExecStartPost = recordDeployment;
      };
      unitConfig.OnFailure = ["auto-deploy-failed.service"];
    };

    systemd.services.auto-deploy-failed = {
      description = "Record and report a failed automatic deployment";
      serviceConfig.Type = "oneshot";
      script = ''
        rev=""
        if [ -f ${stateDir}/pending ]; then
          rev="$(${pkgs.coreutils}/bin/cat ${stateDir}/pending)"
          ${pkgs.coreutils}/bin/mv ${stateDir}/pending ${stateDir}/failed
        fi
        echo "Deploy of ''${rev:-unknown commit} failed; it is skipped until ${dCfg.branch} moves again."
        ${lib.optionalString (notifyBin != "") ''
          ${notifyBin} "${host}: deploy of ''${rev:0:7} failed, see journalctl -u nixos-upgrade" "rotating_light" || true
        ''}
      '';
    };
  };
}
