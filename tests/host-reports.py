"""Exercise the bundled MenuHost and the compiled bridge, without a real child."""
from contextlib import redirect_stdout
from hashlib import sha256
from io import StringIO
from pathlib import Path
import subprocess
import sys
from types import ModuleType
from zipfile import ZipFile


def deny(event, args):
    if event in ("subprocess.Popen", "os.system", "os.startfile", "socket.__new__"):
        raise AssertionError(event)


sys.addaudithook(deny)
root = Path.cwd()
assert sys.flags.isolated and __debug__ and (root / "bridge.py").is_file()
archive = Path(sys.argv[1])
assert sha256(archive.read_bytes()).hexdigest() == sys.argv[2]
net = root / "net"
net.mkdir()
(net / "__init__.py").touch()
with ZipFile(archive) as z:
    (net / "menu_host.py").write_bytes(z.read("OpenSpace-Coop/net/menu_host.py"))
sys.path.insert(0, str(root))
slots = sys.modules["net.host_slots"] = ModuleType("net.host_slots")
slots.slot_rows = lambda p: [("New", "")] * 3
slots.select_slot = lambda p, i: p / ("Story%d.json" % i)
launch = sys.modules["launch"] = ModuleType("launch")
launch.ROOT = root
launch.MOD_VERSION = "v0.5.1"
launch.check_files = lambda: "012345abcdef"
launch.setup = lambda game: None
launch.check_game = lambda build: build
play = sys.modules["play"] = ModuleType("play")
import bridge
from net import menu_host as m


class Child:
    def __init__(self, cmd, *, cwd, stdin, stderr, stdout, env, creationflags):
        assert cwd == root and cmd[5:7] == ["-m", "net.menu_server"]
        assert cmd[cmd.index("--port") + 1] == "12345"
        assert cmd[cmd.index("--capacity") + 1] == "3"
        assert cmd[cmd.index("--campaign") + 1] == str(root / "coop-saves/Story2.json")
        self.marker = Path(cmd[cmd.index("--stop-file") + 1])
        self.log = Path(stdout.name)
        assert self.log == host.folder / ("server%d.log" % host.serial)
        assert self.marker == host.folder / ("stop%d" % host.serial)
        assert not self.marker.exists()
        assert stdin == subprocess.DEVNULL and stderr == subprocess.STDOUT
        assert creationflags == subprocess.CREATE_NO_WINDOW
        self.returncode, data, self.on_stop = plan.pop()
        stdout.write(data)
        self.waits, self.closed = [], False
        children.append(self)

    def poll(self):
        return self.returncode

    def wait(self, timeout):
        self.waits.append(timeout)
        if timeout == 45:
            assert self.marker.exists() and self.returncode is None and not self.closed
            if self.on_stop is None:
                raise subprocess.TimeoutExpired("stand-in", timeout)
            self.returncode = self.on_stop
        else:
            assert timeout == 5 and self.closed and self.returncode is not None
        return self.returncode


class Job:
    def __init__(self, process):
        self.child = process

    def close(self):
        assert not self.child.closed
        self.child.closed = True
        if self.child.returncode is None:
            self.child.returncode = 1


host = m.MenuHost(root, root / "sandbox", "build", ["127.0.0.1"], 12345)
host.note = root / "profile-link.txt"
old = "HOST ENDED 2026-12-29 12:00:00 Jail_20 123 0x00000001 REJECT WIPE\n"
host.note.write_text(old)
original_stop, original_keep = m.MenuHost._stop, m.keep_ends
plan, children, callbacks = [], [], []


def keep(log, note, code):
    assert host.process.closed and host.process.log == log and note == host.note
    assert host.process.returncode == code and host.process.waits[-1] == 5
    callbacks.append((log, code))
    return original_keep(log, note, code)


m.subprocess.Popen, m.ServerJob, m.keep_ends = Child, Job, keep
ready = b"READY 12345\r\n"
event = b"HOST ENDED 2026-12-29 12:30:00 Water_20 3119 0x00000001 "
restart = event + b"CRASH: exception 0xc0000005 at 0xDEADBEEF, in bad-module+1, started again\n"
failure = event + b"REJECT COUNT_LAYOUT\n"
complete = b"Campaign complete. Shared progress saved.\n"


def start(data, exit_code=None, on_stop=0):
    plan.append((exit_code, data, on_stop))
    (host.folder / ("request%d.txt" % (host.serial + 1))).write_text("2 0 3\n")
    host.tick()
    assert not plan
    return children[-1]


def close():
    host.close()
    assert host.process is None and host.job is None and not host.ready


def cases():
    assert m.MenuHost._stop is not original_stop and m.keep_ends is keep
    # These children exit before the first poll. The mod never calls keep_ends.
    for data in (b"10048 port in use\n", b"READY 12346\n", b"READY 12345", b"READY 12345 \n",
                 b"private READY 12345\n", b"\xffREADY 12345\n", b"x\n" * 32769 + ready + b"x\n" * 32769):
        start(data + (b"" if data.endswith(b"12345") else failure), 1)
    start(b"private myname 192.168.1.1\n" + ready + b"Starting Helic_10\n", 0)
    start(ready + b"Starting Learn_30\nChanging level Learn_30 -> Learn_31\nNo world progress for 120 s\n", 1)
    assert not callbacks and host.note.read_text() == old
    # A served child exits without a stop marker, even when the game stays open.
    for code, data in ((0, complete), (0, b"Starting Learn_60\n"), (1, failure)):
        child = start(ready + data)
        assert host.ready
        child.returncode = code
        host.tick()
        assert not child.marker.exists() and child.waits == [5]
        assert callbacks[-1] == (child.log, code)
    # Replacement increments serial *before* stopping the previous child.
    previous = start(ready + b"Starting Bast_22\n")
    current = start(ready + b"Unexpected map boundary: private\n", on_stop=1)
    assert previous.marker.exists() and not current.marker.exists()
    assert callbacks[-1] == (previous.log, 0)
    close()
    assert callbacks[-1] == (current.log, 1)
    assert current.waits == previous.waits == [45, 5]
    child = start(ready + b"No game exit after 30 s.\n", on_stop=None)
    close()
    assert child.marker.exists() and child.waits == [45, 5]
    # The observer takes only complete rows from this child's own bounded log.
    start(ready + restart + b"x" * 70000 + b"\n", 0, 0)
    start(ready + b"Starting Ski_10\n" + complete.rstrip(), 0)
    start(ready + b"Starting Whale_10\n" + (event + b"REJECT LEAK\n") + b"x" * 513 + b"\n", 1)
    start(ready + b"x" * 70000 + b"\n" + restart + b"CAMPAIGN 2 Learn_10 555\n" * 30 + failure, 1)
    # Long-lived server: only the last four restarts are in the bounded report.
    child = start(ready)
    with child.log.open("ab") as out:
        for i in range(6):
            out.write(restart.replace(b"3119", str(6000 + i).encode()))
        out.write(complete)
    close()
    # A missing log, different marker or different folder is never attributed.
    child = start(ready + failure)
    child.log.unlink()
    close()
    child = start(ready + failure)
    child.returncode = 1
    host.stop_file = host.folder / "stop999"
    close()
    child = start(ready + failure)
    child.returncode = 1
    folder, host.folder = host.folder, root
    close()
    host.folder = folder
    assert len(callbacks) == 10 and host.note.read_text().startswith(old)
    assert host.note.read_text().count("REJECT COUNT_LAYOUT") == 3
    assert all(c.closed and c.waits[-1] == 5 for c in children)
    return 17


play.main = cases
output = StringIO()
with redirect_stdout(output):
    assert bridge.main("prepare", "fake") == 0 and not output.getvalue()
    assert bridge.main("play", "fake") == 17
assert m.MenuHost._stop is original_stop and m.keep_ends is keep
lines = output.getvalue().splitlines()
assert lines[0] == "RT-MOD v0.5.1"
assert lines.count("RT-MENU BEGIN") == 13
assert [s[12:] for s in lines if s.startswith("RT-MENU END ")] == [
    "EXIT 00000000", "EXIT 00000001", "EXIT 00000000", "EXIT 00000000",
    "EXIT 00000001", "STOP 00000000", "STOP 00000001", "STOP 00000001",
    "EXIT 00000000", "EXIT 00000000", "EXIT 00000001", "EXIT 00000001", "STOP 00000000"]
assert sum("started again" in s for s in lines) == 5
assert all(s not in output.getvalue() for s in ("6000", "6001", "Jail_20", "LEAK", "bad-module", "DEADBEEF"))
assert all(str(i) in output.getvalue() for i in range(6002, 6006))
print(output.getvalue(), end="")
