{
  config,
  pkgs,
  mod,
  ...
}: {
  imports = [
    ./hardware-configuration.nix
    ./disk.nix
    ./users.nix
    ./boot.nix
    ./packages.nix
    ./monitors.nix
    ../base-system.nix
  ];

  networking.hostName = "lighthouse";

  networking.networkmanager = {
    enable = true;
    wifi.powersave = false;
    wifi.macAddress = "permanent";
    wifi.scanRandMacAddress = false;
  };
  systemd.services.NetworkManager-wait-online.enable = false;

  # Prevent Intel CNVi Wi-Fi (AX201 / AX211 - iwlwifi) from dropping connection during streaming
  boot.extraModprobeConfig = ''
    options iwlmvm power_scheme=1
    options iwlwifi power_save=0
    options iwlwifi uapsd_disable=1
  '';

  # Prefer primary monitor (Acer XZ272U V on HDMI 5 / extra4) over secondary
  # monitor (Samsung LS24AG32x on HDMI 4 / extra3) when both share the AMD HDMI/DP card.
  services.pipewire.wireplumber.extraConfig."51-primary-monitor-audio" = {
    "device.profile.priority.rules" = [
      {
        matches = [
          {"device.name" = "alsa_card.pci-0000_03_00.1";}
        ];
        actions = {
          update-props = {
            priorities = [
              "output:hdmi-stereo-extra4"
              "output:hdmi-stereo-extra3"
            ];
          };
        };
      }
    ];
  };

  system.stateVersion = "24.05";
}
