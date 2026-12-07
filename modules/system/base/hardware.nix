{lib, ...}: {
  options.device.hasBattery = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "Whether the host device has a battery.";
  };
}
