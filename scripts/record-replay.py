"""Record the active simulator between the replay's ready and done markers."""

import signal
import subprocess
import sys
import time
from pathlib import Path


simulator, directory, output = sys.argv[1:]
markers, out = Path(directory), Path(output)
with (out / "recordVideo.txt").open("wb") as log:
    recorder = subprocess.Popen(
        ["xcrun", "simctl", "io", simulator, "recordVideo", "--codec=h264", "--force", str(out / "scroll-replay.mp4")],
        stdout=log, stderr=log, start_new_session=True,
    )
    try:
        deadline = time.monotonic() + 15
        while not (out / "scroll-replay.mp4").exists() and time.monotonic() < deadline and recorder.poll() is None:
            time.sleep(0.25)
        if recorder.poll() is not None:
            raise SystemExit("Simulator recorder exited before replay")
        (markers / "farlink-replay-start").touch()
        deadline = time.monotonic() + 35
        while not (markers / "farlink-replay-done").exists() and time.monotonic() < deadline:
            time.sleep(0.25)
    finally:
        if recorder.poll() is None:
            recorder.send_signal(signal.SIGINT)
        try:
            recorder.wait(timeout=15)
        except subprocess.TimeoutExpired:
            recorder.kill()
            recorder.wait()
            raise SystemExit("Simulator recorder did not finalize the video after SIGINT")
