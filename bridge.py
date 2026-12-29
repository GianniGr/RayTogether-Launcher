"""Use the installed mod's own validation, shared save slots and host API."""
import asyncio
import json
from pathlib import Path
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
    if action == "play":
        # play.main returns the unsigned Windows game exit code. Sending it
        # through sys.exit unchanged loses native exceptions as 0xffffffff.
        import play
        previous = sys.argv
        try:
            sys.argv = ["play.py", "--compatibility", compat]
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
