"""Exercise the capture ports without reading the runner's desktop."""
import os
import pathlib
import struct
import subprocess
import sys
import tempfile
import zlib

binary = pathlib.Path(sys.argv[1]).resolve()


def run(*args, expected=0):
    proc = subprocess.run([binary, *args], cwd=work, env=env, capture_output=True, timeout=15)
    if proc.returncode != expected:
        raise RuntimeError((args, proc.returncode, proc.stderr))
    return proc.stdout


def chunk(tag, data):
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))


with tempfile.TemporaryDirectory() as directory:
    state = pathlib.Path(directory)
    work = state / "output"
    work.mkdir()
    env = dict(os.environ, XDG_STATE_HOME=directory, HOME=directory, LOCALAPPDATA=directory)
    source = work / "two pixels.png"
    target = work / "result.png"
    signature = b"\x89PNG\r\n\x1a\n"
    sample = bytes([11, 22, 33, 44])
    header = struct.pack(">IIBBBBB", 2, 1, 8, 6, 0, 0, 0)
    row = b"\x00" + bytes([1, 2, 3, 255]) + sample
    source.write_bytes(signature + chunk(b"IHDR", header) +
                       chunk(b"IDAT", zlib.compress(row)) + chunk(b"IEND", b""))
    assert b"--out" in run("--help")
    assert b"--edit" in run("shot", "--help")
    assert b"edit FILE" in run("edit", "--help")
    for command in ("pin", "area", "fullscreen", "text"):
        assert command.encode() in run(command, "--help")
    run("pin", expected=2)
    run("record", "--mp4", "--gif", expected=1)
    assert b"--region" in run("scroll", "--help")
    assert b"--preview" in run("scroll", "--help")
    assert b"--print-screen" in run("daemon", "--help")
    run("daemon", "--no-shortcuts", "--print-screen", expected=1)
    assert b"--seconds" in run("record", "--help")
    run("record", "--seconds", "0", expected=2)
    run("record", "--fps", "0", expected=2)
    run("scroll", "--seconds", "-1", expected=2)
    run("record", "--full", "--region", "0,0,10,10", expected=1)
    run("edit", expected=2)
    run("edit", "missing.png", expected=1)
    # A second interactive request exits before loading the image. Closing
    # the owner must allow the next request, even with the lock file left.
    lock, = state.rglob("editor.lock")
    with lock.open("r+b") as owner:
        if os.name == "nt":
            import msvcrt
            msvcrt.locking(owner.fileno(), msvcrt.LK_NBLCK, 1)
        else:
            import fcntl
            fcntl.flock(owner, fcntl.LOCK_EX | fcntl.LOCK_NB)
        run("edit", "missing.png")
    run("edit", "missing.png", expected=1)
    assert run("--version").startswith(b"shotlet ")
    run("shot", "--from", source.name, "--sel", "1,0,1,1", "-o", target.name)
    png = target.read_bytes()
    assert png[:8] == signature
    assert png[16:26] == struct.pack(">IIBB", 1, 1, 8, 6)
    # All PNG predictors are zero at the first pixel.
    assert zlib.decompress(png[41:])[1:] == sample
    run("shot", "--from", source.name, "--out", target.name, expected=1)
    assert target.read_bytes() == png
    run("shot", "--from", source.name, "--sel", "0,0,0,1", expected=2)
    run("shot", "--from", source.name, "--sel", "4,0,1,1", expected=1)
    run("shot", "--from", "missing.png", expected=1)
    run("edit", source.name, "--out", target.name, expected=1)
    assert target.read_bytes() == png
    assert set(work.iterdir()) == {source, target}
    run("shot", "--from", source.name)
    run("shot", "--from", source.name)
    assert (work / "shotlet.png").read_bytes() == (work / "shotlet-1.png").read_bytes()
    assert not run("history")
    run("history", "../bad-id", expected=1)
    run("shot", "--from", source.name, "--history", "--out", "kept.png")
    capture_id, size = run("history").split()
    assert len(capture_id) == 22 and size == b"2x1"
    entry, = state.rglob(capture_id.decode())
    assert (entry / "image.png").read_bytes() == (work / "kept.png").read_bytes()
    assert (entry / "thumb.png").is_file()
    assert not (entry / "source.png").exists()
    assert not (entry / "doc").exists()
    run("shot", "--from", source.name, "--editable-history", expected=1)
    run("record", "--pause", "--stop", expected=1)
    run("settings", "--set", "default_thickness=6")
    assert b"default_thickness=6" in run("settings").splitlines()
    run("settings", "--set", "default_thickness=bad", expected=1)
    assert b"default_thickness=6" in run("settings").splitlines()
    run("settings", "--set", "default_thickness=4")
    assert b"default_thickness=4" in run("settings").splitlines()
