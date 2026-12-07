"""org.freedesktop.FileManager1 on top of yazi.

Apps use this D-Bus interface for "Show in folder" (browsers' downloads,
chat clients, IDEs). Each call opens one Ghostty window running yazi; with
several entries yazi opens one tab per entry, and a file is shown hovered
in its directory.
"""

import asyncio
import os
import subprocess
from urllib.parse import unquote, urlparse

from dbus_fast import BusType, RequestNameReply
from dbus_fast.aio import MessageBus
from dbus_fast.service import ServiceInterface, method

BUS_NAME = "org.freedesktop.FileManager1"
OBJECT_PATH = "/org/freedesktop/FileManager1"
TERMINAL = ["ghostty", "--class=org.yazi.yazi", "-e", "yazi"]


def to_paths(uris: list[str]) -> list[str]:
    paths = []
    for uri in uris:
        parsed = urlparse(uri)
        if parsed.scheme not in ("", "file"):
            continue
        path = unquote(parsed.path)
        if os.path.exists(path) and path not in paths:
            paths.append(path)
    return paths


def open_yazi(uris: list[str], startup_id: str) -> None:
    paths = to_paths(uris)
    if not paths:
        return
    env = dict(os.environ)
    if startup_id:
        # Lets the compositor focus the new window (xdg-activation).
        env["XDG_ACTIVATION_TOKEN"] = startup_id
    subprocess.Popen(
        [*TERMINAL, *paths],
        env=env,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )


class FileManager1(ServiceInterface):
    def __init__(self) -> None:
        super().__init__(BUS_NAME)

    # dbus-fast reads the D-Bus signatures from the annotations.
    @method()
    def ShowFolders(self, uris: "as", startup_id: "s"):
        open_yazi(uris, startup_id)

    @method()
    def ShowItems(self, uris: "as", startup_id: "s"):
        open_yazi(uris, startup_id)

    @method()
    def ShowItemProperties(self, uris: "as", startup_id: "s"):
        open_yazi(uris, startup_id)


async def main() -> None:
    bus = await MessageBus(bus_type=BusType.SESSION).connect()
    bus.export(OBJECT_PATH, FileManager1())
    reply = await bus.request_name(BUS_NAME)
    if reply not in (
        RequestNameReply.PRIMARY_OWNER,
        RequestNameReply.ALREADY_OWNER,
    ):
        raise SystemExit(f"{BUS_NAME} is owned by another file manager")
    try:
        await bus.wait_for_disconnect()
    except (EOFError, OSError):
        pass  # the session bus went away, e.g. on logout


asyncio.run(main())
