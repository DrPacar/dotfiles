"""Point each trusted KDE Connect device at its own ~/shared/<name> folder."""

import configparser
import subprocess
from pathlib import Path

CONFIG_DIR = Path.home() / ".config" / "kdeconnect"
SHARED_DIR = Path.home() / "shared"


def read_ini(path: Path) -> configparser.ConfigParser:
    # KConfig values may contain '%', which interpolation would reject.
    parser = configparser.ConfigParser(interpolation=None)
    parser.optionxform = str
    parser.read(path)
    return parser


def folder_name(device_id: str, name: str) -> str:
    safe = "".join(c for c in name if c.isalnum() or c in "-_ ").strip()
    return safe or device_id


def sync_device(device_id: str, name: str) -> None:
    target = SHARED_DIR / folder_name(device_id, name)
    target.mkdir(parents=True, exist_ok=True)

    config_file = CONFIG_DIR / device_id / "kdeconnect_share" / "config"
    config = read_ini(config_file)
    if config.get("General", "incoming_path", fallback=None) == str(target):
        return

    if not config.has_section("General"):
        config.add_section("General")
    config.set("General", "incoming_path", str(target))
    config_file.parent.mkdir(parents=True, exist_ok=True)
    with config_file.open("w") as f:
        config.write(f, space_around_delimiters=False)

    # Make the running daemon pick up the new path; harmless if it is down.
    subprocess.run(
        [
            "busctl", "--user", "call", "org.kde.kdeconnect",
            f"/modules/kdeconnect/devices/{device_id}",
            "org.kde.kdeconnect.device", "reloadPlugins",
        ],
        check=False,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )
    print(f"{name}: incoming files go to {target}")


def main() -> None:
    trusted = CONFIG_DIR / "trusted_devices"
    if not trusted.exists():
        return
    devices = read_ini(trusted)
    for device_id in devices.sections():
        name = devices.get(device_id, "name", fallback=device_id)
        sync_device(device_id, name)


main()
