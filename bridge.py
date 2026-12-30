"""Use the installed mod's own validation, shared save slots and host API."""
import asyncio
from contextlib import contextmanager
import json
from pathlib import Path
import re
import subprocess
import sys

sys.path.insert(0, str(Path.cwd()))
import launch


LEVELS = {
    code.lower(): title
    for codes, title in (
        ("Jail_10", "Prologue: Stormy Seas"), ("Jail_20", "Prologue: The Jail"),
        ("Learn_10", "The Woods of Light"), ("Mapmonde", "The Hall of Doors"),
        ("Learn_30 Learn_31 Bast_20 Bast_22 Learn_60", "The Fairy Glade"),
        ("Raycap", "Level recap"), ("Bonux", "Bonus level"),
        ("Ski_10 Ski_60", "The Marshes of Awakening"), ("Batam_10 Batam_20", "The Pirate Prison Ship"),
        ("Chase_10 Chase_22", "The Bayou"), ("Ly_10", "The Walk of Life"),
        ("Nego_10", "Council Chamber of the Teensies"), ("Water_10 Water_20", "The Sanctuary of Water and Ice"),
        ("Poloc_10", "The First Mask"), ("Poloc_20", "The Second Mask"),
        ("Poloc_30", "The Third Mask"), ("Poloc_40", "The Fourth Mask"),
        ("Rodeo_10 Rodeo_40 Rodeo_60", "The Menhir Hills"), ("Vulca_10 Vulca_20", "The Cave of Bad Dreams"),
        ("GLob_30 GLob_10 GLob_20", "The Canopy"), ("Whale_00 Whale_05 Whale_10", "Whale Bay"),
        ("Plum_00 Plum_20 Plum_10", "The Sanctuary of Stone and Fire"),
        ("Bast_09 Bast_10 Cask_10 Cask_30", "The Echoing Caves"), ("Nave_10 Nave_15 Nave_20", "The Precipice"),
        ("Seat_10 Seat_11", "The Top of the World"), ("Earth_10 Earth_20 Earth_30", "The Sanctuary of Rock and Lava"),
        ("Ly_20", "The Walk of Power"), ("Helic_10 Helic_20 Helic_30", "Beneath the Sanctuary of Rock and Lava"),
        ("Morb_00 Morb_10 Morb_20", "Tomb of the Ancients"), ("Learn_40 Ball Ile_10 Mine_10", "The Iron Mountains"),
        ("Boat01 Boat02 Astro_00 Astro_10", "The Prison Ship"), ("Rhop_10", "The Crow’s Nest"),
        ("End_10", "Ending"), ("Staff_10", "Credits"),
    ) for code in codes.split()
}


def menu_report(log, port, code):
    """One served Host Game, after the child has exited, before sandbox cleanup.

    The supervisor creates stopN only when it asks the live server to stop.
    No player profile, link history or other launch's files are consulted.
    """
    match = re.fullmatch(r"server([0-9]+)\.log", log.name)
    if not match or not isinstance(code, int) or not 1 <= port <= 65535:
        return
    requested = log.with_name("stop" + match[1]).is_file()
    rows = []
    # READY can precede both the supervisor's first poll and a long session.
    # Confirm the exact port from this launch, even when the child already died.
    with log.open("rb") as stream:
        head = stream.read(65536)
        size = stream.seek(0, 2)
        if size <= len(head):
            tail = head
        else:
            stream.seek(size - 65537)
            # Drop a partial line, retaining a row exactly at the boundary.
            tail = stream.read(65537).partition(b"\n")[2]
    ready = re.compile(rb"(?m)^READY " + str(port).encode("ascii") + rb"\r?\n")
    bound = ready.search(tail)
    if bound:
        tail = tail[bound.end():]
    elif not ready.search(head):
        return
    # A final partial write is not a completion or an engine diagnosis.
    for raw in tail.split(b"\n")[:-1]:
        if len(raw) > 512:
            continue
        line = raw.rstrip(b"\r").decode("ascii", "replace")
        if line == "Campaign complete. Shared progress saved.":
            rows.append(line)
            continue
        change = re.fullmatch(r"Changing level (\w+) -> (\w+)", line)
        if change and change[1].lower() in LEVELS and change[2].lower() in LEVELS:
            rows.append(line)
            continue
        if re.fullmatch(r"(?:Starting [A-Za-z0-9_]+|CAMPAIGN [0-9]{1,10} [A-Za-z0-9_]+ [0-9]{1,10})", line):
            if line.split()[-1 if line.startswith("Starting ") else -2].lower() in LEVELS:
                rows.append(line)
            continue
        if line.startswith("HOST ENDED "):
            # Do not forward the exception address, module or arbitrary text.
            hit = re.fullmatch(r"(HOST ENDED [0-9-]{10} [0-9:]{8} ([A-Za-z0-9_]{1,16}) "
                               r"[0-9]{1,10} 0x[0-9a-fA-F]{8}) (.*)", line)
            if hit and hit[2].lower() in LEVELS:
                reason = re.match(r"(?:REJECT (?:COLLECTIBLES|PLAYER|HEALTH|WIPE|PREVIOUS|OPENING|OPENING_PARTY|"
                                  r"OPENING_IDENTITY|ESCORT_AWARDS|PREVIEW_LAYOUT|COUNT_LATE|COUNT_LAYOUT|"
                                  r"COUNT_PENDING|COUNT_UNREAD|COUNT_DIFFERS|COUNT_UNSEEN|COUNT_SPLIT|"
                                  r"LEDGER_FILE|LEDGER_FIT)|CRASH: exception (?:0x)?[0-9A-Fa-f]{8})\b", hit[3])
                again = ", started again" if line.endswith(", started again") else ""
                rows.append(hit[1] + " " + (reason[0] if reason else "no reason written") + again)
                continue
        for category in ("The engine rejected the campaign rules", "Snapshot relay stopped",
                         "No world progress", "Engine exceeded the active session timeout",
                         "The engine did not emit snapshots", "Timed out publishing seats",
                         "Invalid engine boundary", "Checkpoint", "Wipe", "Cannot lock",
                         "Unexpected map boundary", "Invalid map entry", "No valid saved checkpoint",
                         "Cannot save the Story ending", "No game exit after 30 s.", "[Errno 28]", "[WinError 112]"):
            if line.startswith(category):
                rows.append(category)
                break
    print("RT-MENU BEGIN", flush=True)
    # Keep a restart visible even if the host goes on through many level changes.
    endings = [i for i, row in enumerate(rows) if row.startswith("HOST ENDED ")][-4:]
    for i, row in enumerate(rows):
        if i in endings or (i >= len(rows)-12 and not row.startswith("HOST ENDED ")):
            print("RT-MENU", row, flush=True)
    print("RT-MENU END", "STOP" if requested else "EXIT", f"{code & 0xffffffff:08X}", flush=True)


@contextmanager
def watch_menu(root):
    # The supervisor keeps its own link history only if it polled READY while
    # the child was alive. Check the log at teardown in either case. Leave its
    # stop, wait, job ownership and keep_ends callback intact.
    if not (root / "net/menu_host.py").is_file():
        yield
        return
    from net import menu_host
    supervisor = getattr(menu_host, "MenuHost", None)
    stop = getattr(supervisor, "_stop", None)
    if not callable(stop):
        yield
        return

    def observed(host):
        child = getattr(host, "process", None)
        log = getattr(host, "log", None)
        marker = getattr(host, "stop_file", None)
        port = getattr(host, "port", None)
        result = stop(host)
        try:
            if (child is not None and log is not None and log.parent == host.folder
                    and marker == log.with_name("stop" + log.stem[6:])):
                menu_report(log, port, child.returncode)
        except (OSError, ValueError, TypeError, AttributeError):
            pass  # Diagnostics must not change the game's return or shutdown.
        return result

    supervisor._stop = observed
    try:
        yield
    finally:
        supervisor._stop = stop


def describe(path):
    """Use the host's read-only recovery choice, not arbitrary file activity."""
    from net import checkpoints, generated_lums, host, host_slots
    try:
        state = host_slots._inspect(path)
        if state is None:
            return {"State": "new"}
        report, _ = state
        campaign = host.Campaign(path, None, inspect=True)
        if campaign.revision != report["revision"] or campaign.level != report["level"]:
            raise ValueError("Save changed")
        current = host.Progress._snapshot(path, campaign.revision, campaign.snapshot)
        source = path if campaign.source == "campaign" else Path(str(path) + ".recovery")
        snapshot = current.entry_data(campaign.level)
        if report["tick"] is not None:
            selected, record = current.choice(campaign.level, 0xffffffff)
            if selected != report["selected"] or not record or record[0] != report["tick"]:
                raise ValueError("Checkpoint changed")
            snapshot = record[2]
            source = {"primary": current.path, "backup": current.backup, "earned": current.earned}[report["selected"]]
        elif report["completed"]:
            source = Path(str(path) + ".complete.json")
        # PC hub collection: 999 ordinary yellow Lums plus the secret Lum.
        # No ordinary pickup awards bit 1395. Visits aren't completion flags.
        keys = (generated_lums.GATE_KEYS - {1395}) | {1014}
        owned = checkpoints.registered_awards(snapshot, keys)
        lums = len(owned) if owned is not None else None
        if snapshot is None and campaign.revision == 1 and campaign.level.lower() == "jail_10":
            lums = 0
        return {
            "State": "complete" if report["completed"] else "continue",
            "Identity": json.loads(campaign.snapshot).get("campaign_id", "legacy"),
            "Level": LEVELS.get(campaign.level.lower(), campaign.level.replace("_", " ")),
            "Lums": lums, "Saved": int(source.stat().st_mtime),
        }
    except (OSError, ValueError, KeyError, TypeError):
        return {"State": "unreadable"}


def run_server(host, args):
    """One mod relay, one roster, two explicit addresses on the same TCP port."""
    address = str(args.bind)
    draining = set()

    class RelayListener:
        # The mod stops accepting, awaits listener shutdown, then sends FIN to
        # the players. New asyncio versions wait for those players in that first
        # await. Defer the full drain until the mod has closed its transports.
        def __init__(self, server):
            self.server = server

        def __getattr__(self, name):
            return getattr(self.server, name)

        async def wait_closed(self):
            task = asyncio.create_task(self.server.wait_closed())
            draining.add(task)
            task.add_done_callback(draining.discard)
            await asyncio.sleep(0)

    class ServerLoop(asyncio.ProactorEventLoop):
        async def create_server(self, factory, host=None, port=None, **kwargs):
            if host != address or port != args.port:
                return await super().create_server(factory, host, port, **kwargs)
            # Both sockets must bind before the mod announces READY.
            interfaces = address if address == "127.0.0.1" else [address, "127.0.0.1"]
            server = await super().create_server(factory, interfaces, port, **kwargs)
            return RelayListener(server) if sys.version_info >= (3, 12) else server

    async def serve():
        try:
            await host.run(args)
        finally:
            if draining:
                await asyncio.wait(draining, timeout=2)

    loop = ServerLoop()
    try:
        asyncio.set_event_loop(loop)
        loop.run_until_complete(serve())
    finally:
        asyncio.set_event_loop(None)
        loop.close()


def main(action, game, *options):
    root = Path.cwd()
    if launch.ROOT != root:
        raise ValueError("Unexpected multiplayer installation.")
    if action == "slots":
        from net import host_slots
        print(json.dumps([describe(host_slots.slot_path(root / "coop-saves", n)) for n in (1, 2, 3)]))
        return 0
    build = launch.check_files()
    try:
        launch.setup(game)
        compat = launch.check_game(build)
    except ValueError:
        if action != "prepare":
            raise
        print("wrong-input game Choose the complete GOG installation folder with Rayman2.exe and Data.")
        return 10
    if action == "prepare":
        return 0
    version = getattr(launch, "MOD_VERSION", "")
    if isinstance(version, str) and re.fullmatch(r"v[0-9]{1,5}(?:\.[0-9]{1,5}){2}", version):
        print("RT-MOD", version, flush=True)
    if action == "play":
        # play.main returns the unsigned Windows game exit code. Sending it
        # through sys.exit unchanged loses native exceptions as 0xffffffff.
        import play
        previous = sys.argv
        try:
            sys.argv = ["play.py", "--compatibility", compat]
            with watch_menu(root):
                result = play.main()
        finally:
            sys.argv = previous
        if result is None:
            return 0
        return result - (1 << 32) if result >= (1 << 31) else result

    from net import host, host_slots
    address, port, capacity, slot, stop, expected = options
    ip = launch.select_address(root / "server-ip.txt", address)[0]
    if not 1 <= int(port) <= 65535:
        raise ValueError("Select a TCP port from 1 to 65535.")
    if slot == "0":
        mode = ["--level", "Water_10", "--persistent"]
    else:
        save = host_slots.select_slot(root / "coop-saves", int(slot))
        selected = describe(save)
        if selected["State"] not in ("new", "continue") or selected.get("Identity", "new") != expected:
            raise ValueError("The selected story changed. Please select your save again.")
        mode = ["--story", "--campaign", str(save)]
    # Older co-op packages have no in-game confirmation for a solo start.
    lobby = getattr(host, "LauncherLobby", None)
    minimum = "1" if getattr(lobby, "solo_confirmation", False) is True else "2"
    args = host.parse_args(mode + ["--bind", ip, "--port", port, "--capacity", capacity,
                                  "--players", minimum, "--stop-file", stop])
    args.compatibility = compat
    args.session_status = True
    if not Path(stop).exists():
        run_server(host, args)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(*sys.argv[1:]))
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as error:
        sys.exit(str(error))
