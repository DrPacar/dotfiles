{
  config,
  lib,
  ...
}: let
  inherit (lib) mkEnableOption mkOption types;
  inherit (import ../_lib.nix) mkNotificationOptions;
in {
  options.server.supervisor = {
    enable = mkEnableOption "the declarative service supervisor (liveness probes, failed-unit revival, alerting)" // {default = true;};

    intervalSec = mkOption {
      type = types.ints.between 15 3600;
      default = 60;
      description = "Seconds between supervision passes.";
    };

    restartCooldownSec = mkOption {
      type = types.ints.unsigned;
      default = 600;
      description = "Minimum seconds between two probe-triggered restarts of the same service.";
    };

    maxProbeRestarts = mkOption {
      type = types.ints.positive;
      default = 3;
      description = "Probe-triggered restarts allowed within restartWindowSec before automatic restarts are paused (circuit breaker) and an escalation alert is sent.";
    };

    restartWindowSec = mkOption {
      type = types.ints.positive;
      default = 3600;
      description = "Sliding window for maxProbeRestarts.";
    };

    reminderIntervalSec = mkOption {
      type = types.ints.unsigned;
      default = 21600;
      description = "Re-send an alert for an incident that is still open after this many seconds (0 disables reminders).";
    };

    journalLines = mkOption {
      type = types.ints.unsigned;
      default = 15;
      description = "Journal lines of a failed unit attached to its failure alert (0 disables).";
    };

    probeConcurrency = mkOption {
      type = types.ints.positive;
      default = 8;
      description = "Maximum number of probes executed in parallel during one pass.";
    };

    crashLoop = {
      restarts = mkOption {
        type = types.ints.positive;
        default = 5;
        description = "Automatic systemd restarts within crashLoop.windowSec that mark a service as crash-looping (alert only; systemd keeps restarting). Catches units configured to restart forever (StartLimitIntervalSec=0) that never reach the failed state.";
      };

      windowSec = mkOption {
        type = types.ints.positive;
        default = 900;
        description = "Sliding window for crash-loop detection.";
      };
    };

    failedRecovery = {
      enable = mkEnableOption "reviving supervised units that exhausted their systemd start limit" // {default = true;};

      initialDelaySec = mkOption {
        type = types.ints.positive;
        default = 300;
        description = "Delay before the first revival attempt of a failed unit; doubles with every further attempt.";
      };

      maxDelaySec = mkOption {
        type = types.ints.positive;
        default = 3600;
        description = "Upper bound for the exponential revival backoff.";
      };
    };

    systemdDefaults = {
      restartSec = mkOption {
        type = types.str;
        default = "10s";
        description = "Default RestartSec= for supervised units (applied with mkDefault).";
      };

      restartSteps = mkOption {
        type = types.ints.unsigned;
        default = 5;
        description = "Default RestartSteps= (exponential restart delay growth) for supervised units.";
      };

      restartMaxDelaySec = mkOption {
        type = types.str;
        default = "2min";
        description = "Default RestartMaxDelaySec= for supervised units.";
      };

      startLimitBurst = mkOption {
        type = types.ints.positive;
        default = 5;
        description = "Default StartLimitBurst= for supervised units; once exhausted the unit fails and OnFailure= alerts.";
      };

      startLimitIntervalSec = mkOption {
        type = types.ints.unsigned;
        default = 900;
        description = "Default StartLimitIntervalSec= for supervised units.";
      };
    };

    cli.enable = mkEnableOption "the 'server-supervisor' status/reset CLI and its server-check registration" // {default = true;};

    notifications = mkNotificationOptions {
      inherit lib config;
      serviceName = "the server supervisor";
    };
  };
}
