{...}: let
  primaryMonitor = "desc:Acer Technologies XZ272U V";
  secondaryMonitor = "desc:Samsung Electric Company LS24AG32x";
in {
  displays = {
    drmDevices = [
      "/dev/dri/by-path/pci-0000:03:00.0-card" # AMD Radeon RX 6600 (Primary)
      "/dev/dri/by-path/pci-0000:00:02.0-card" # Intel UHD 770 (Fallback)
    ];

    monitors = [
      {
        output = primaryMonitor;
        mode = "2560x1440@165";
        position = "1920x0";
        scale = 1;
      }
      {
        output = secondaryMonitor;
        mode = "1920x1080@165";
        position = "0x176";
        scale = 1;
      }
      {
        output = "";
        mode = "preferred";
        position = "auto";
        scale = 1;
      }
    ];

    workspaces =
      map (i: {
        workspace = toString i;
        monitor = primaryMonitor;
        default = i == 1;
      }) [1 2 3 4 5]
      ++ map (i: {
        workspace = toString i;
        monitor = secondaryMonitor;
        default = i == 6;
      }) [6 7 8 9 10];
  };
}
