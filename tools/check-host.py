"""Run native adapters on generated input, never on a developer's desktop."""
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile

exe = pathlib.Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory() as directory:
    work = pathlib.Path(directory)
    env = os.environ.copy()
    env["XDG_STATE_HOME"] = directory
    env.pop("CHECK_MP4", None)
    if shutil.which("ffmpeg") and shutil.which("ffprobe"):
        encoders = subprocess.check_output(["ffmpeg", "-hide_banner", "-encoders"])
        if b"libx264 " in encoders:
            env["CHECK_MP4"] = "1"
    subprocess.run([exe], cwd=work, env=env, check=True, timeout=40)
    gif = (work / "gif").read_bytes()
    assert gif.startswith(b"GIF89a") and gif.endswith(b";")
    if "CHECK_MP4" in env:
        length = subprocess.check_output(["ffprobe", "-v", "error", "-show_entries",
                                          "format=duration", "-of", "csv=p=0", work / "mp4"])
        assert abs(float(length) - 1) < 0.01, length
        if sys.platform == "linux":
            tracks = subprocess.check_output(["ffprobe", "-v", "error", "-show_entries",
                                              "stream=codec_name", "-of", "csv=p=0", work / "audio"])
            assert b"aac" in tracks and b"h264" in tracks, tracks
