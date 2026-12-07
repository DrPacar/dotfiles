# Routes "Show in folder" from other apps to yazi instead of Nautilus.
{pkgs, ...}: let
  busName = "org.freedesktop.FileManager1";

  filemanager1 =
    pkgs.writers.writePython3Bin "yazi-filemanager1" {
      libraries = [pkgs.python3Packages.dbus-fast];
      # D-Bus signatures like "as" in annotations are not Python types.
      flakeIgnore = ["F722" "F821"];
    }
    (builtins.readFile ./filemanager1.py);
in {
  # Started on demand by D-Bus; ghostty and yazi come from the user profile.
  systemd.user.services.yazi-filemanager1 = {
    Unit.Description = "FileManager1 D-Bus service backed by yazi";
    Service = {
      Type = "dbus";
      BusName = busName;
      ExecStart = "${filemanager1}/bin/yazi-filemanager1";
    };
  };

  # Service files in XDG_DATA_HOME take precedence over the system-wide
  # one that Nautilus installs for the same name.
  xdg.dataFile."dbus-1/services/${busName}.service".text = ''
    [D-BUS Service]
    Name=${busName}
    Exec=${filemanager1}/bin/yazi-filemanager1
    SystemdService=yazi-filemanager1.service
  '';
}
