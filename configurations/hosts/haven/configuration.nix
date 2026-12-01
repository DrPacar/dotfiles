{
  config,
  pkgs,
  lib,
  mod,
  ...
}: {
  imports = [
    ./hardware-configuration.nix
    ./disk.nix
    ./users.nix
    ./boot.nix
    ./packages.nix
    ../base-system.nix
  ];

  networking = {
    hostName = "haven";
    useNetworkd = true;
    useDHCP = false;
    networkmanager.enable = false;
  };

  systemd.network = {
    enable = true;
    networks."10-lan" = {
      matchConfig.Name = "eno1";
      address = ["192.168.0.2/24"];
      routes = [
        {
          Gateway = "192.168.0.1";
          Metric = 100;
        }
      ];
      networkConfig = {
        DHCP = "no";
        IPv6AcceptRA = true;
        IgnoreCarrierLoss = "3s";
      };
    };
    wait-online.extraArgs = ["--interface=eno1"];
  };

  # Headless server: disable desktop / audio services from base-system.nix
  services.pipewire.enable = lib.mkForce false;
  security.rtkit.enable = lib.mkForce false;
  services.printing.enable = lib.mkForce false;
  services.flatpak.enable = lib.mkForce false;
  xdg.portal.enable = lib.mkForce false;

  # Power efficiency & hardware power saving
  powerManagement = {
    enable = true;
    cpuFreqGovernor = "powersave";
    powertop.enable = true;
    scsiLinkPolicy = "med_power_with_dipm";
  };

  # Exclude eno1 and NVMe controllers from PCI runtime PM after powertop --auto-tune
  systemd.services.powertop.serviceConfig.ExecStartPost = [
    (pkgs.writeShellScript "powertop-keep-critical-awake" ''
      if [ -w /sys/class/net/eno1/device/power/control ]; then
        echo on > /sys/class/net/eno1/device/power/control
      fi
      for f in /sys/class/nvme/*/device/power/control; do
        if [ -w "$f" ]; then
          echo on > "$f"
        fi
      done
    '')
  ];

  # Size eno1 RX/TX ring buffers for sustained NAS, WireGuard, and Tailscale bursts
  systemd.services.tune-eno1 = {
    description = "Configure eno1 NIC ring buffers";
    wantedBy = ["multi-user.target"];
    wants = ["sys-subsystem-net-devices-eno1.device"];
    after = ["sys-subsystem-net-devices-eno1.device"];
    before = ["systemd-networkd.service" "network.target"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = pkgs.writeShellScript "tune-eno1" ''
        set -euo pipefail
        read -r cur_rx cur_tx < <(
          LC_ALL=C ${pkgs.ethtool}/bin/ethtool -g eno1 \
            | ${pkgs.gawk}/bin/awk '/Current hardware settings:/{in_cur=1} in_cur && /^RX:/{rx=$2} in_cur && /^TX:/{tx=$2} END{print rx+0, tx+0}'
        )
        if [ "$cur_rx" -ne 1024 ] || [ "$cur_tx" -ne 1024 ]; then
          ${pkgs.ethtool}/bin/ethtool -G eno1 rx 1024 tx 1024
        fi
      '';
    };
  };

  # Set Intel P-State Energy Performance Preference to balance_power
  systemd.services.set-cpu-epp = {
    description = "Set CPU Energy Performance Preference to balance_power";
    wantedBy = ["multi-user.target"];
    after = ["systemd-modules-load.service"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.bash}/bin/bash -c 'for f in /sys/devices/system/cpu/cpu*/cpufreq/energy_performance_preference; do echo balance_power > \"$f\" 2>/dev/null || true; done'";
    };
  };

  # Reduce wakeups and enable audio power saving (keep default 5s dirty writeback to limit power-loss risk)
  boot.kernel.sysctl = {
    "kernel.nmi_watchdog" = 0;
  };
  boot.extraModprobeConfig = ''
    options snd_hda_intel power_save=1
  '';

  # Bound systemd journal disk consumption
  services.journald.settings.Journal = {
    SystemMaxUse = "500M";
    MaxRetentionSec = "1month";
  };

  # Early OOM guardrail against combined multi-slice peaks triggering ZRAM thrashing
  services.earlyoom = {
    enable = true;
    freeMemThreshold = 5;
    freeMemKillThreshold = 2;
    freeSwapThreshold = 10;
    freeSwapKillThreshold = 5;
    reportInterval = 0;
    extraArgs = [
      "-g"
      "--avoid"
      "^(sshd|sshd-session|systemd|systemd-journal|systemd-network|systemd-resolve|systemd-logind|dbus-broker|[.]tailscaled-wra|AdGuardHome|[.]postgres-wrapp|caddy|vaultwarden|beszel-hub|beszel-agent|ntfy|smbd|[.]wsdd-wrapped|smartd)$"
      "--prefer"
      "^(chromium|chrome_crashpad|Xvfb|ffmpeg|tesseract)$"
    ];
  };

  system.stateVersion = "24.05";
}
