"""Verify preview controls, web reload, Apple capture and optional loopback RTMP streaming.

With --silent, only the destinations, YouTube and Twitch are checked, against the build already made. It plays no sound."""

from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import sys
import tempfile
from threading import Thread
import time


ROOT = Path(__file__).resolve().parents[2]
BUILD = ROOT / "build" / "broadcast-tests"


def build_app():
    subprocess.run([
        "xcodebuild", "-project", "Screens.xcodeproj", "-scheme", "Screens",
        "-configuration", "Debug", "-destination", f"platform=macOS,arch={os.uname().machine}",
        "-derivedDataPath", BUILD, "-clonedSourcePackagesDirPath", ROOT / "build" / "packages",
        "-quiet", "build",
    ], cwd=ROOT, check=True)

def build_driver(work, name):
    products = BUILD / "Build/Products/Debug"
    binaries = products / "Screens.app/Contents/MacOS"
    driver = work / name
    architecture = os.uname().machine
    subprocess.run([
        "xcrun", "swiftc", "-parse-as-library", "-target", f"{architecture}-apple-macos14",
        "-I", products, "-Xlinker", "-rpath", "-Xlinker", binaries,
        ROOT / "Tests/Live" / f"{name}.swift", binaries / "Screens.debug.dylib", "-o", driver,
    ], check=True)
    return driver


def verify_output_controls(driver):
    class Page(BaseHTTPRequestHandler):
        requests = 0

        def do_GET(self):
            if self.path != "/":
                self.send_error(404)
                return
            Page.requests += 1
            html = f"<!doctype html><html><head><title>Local page {Page.requests}</title></head><body>Fixture</body></html>".encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/html")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(html)))
            self.end_headers()
            self.wfile.write(html)

        def log_message(self, *args):
            pass

    with HTTPServer(("127.0.0.1", 0), Page) as server:
        worker = Thread(target=server.serve_forever)
        worker.start()
        try:
            address = f"http://127.0.0.1:{server.server_port}/"
            subprocess.run([driver, "--screens-ui-test", f"--web-url={address}"], check=True, timeout=40)
        finally:
            server.shutdown()
            worker.join()


def receive(server, folder, name, interrupted):
    options = [
        "ffmpeg", "-nostdin", "-hide_banner", "-loglevel", "warning",
        "-listen", "1", "-analyzeduration", "200000", "-probesize", "32768",
        "-i", f"{server}/local-check",
    ]
    if interrupted:
        options.extend(["-frames:v", "120"])
    with (folder / f"{name}.log").open("w") as log:
        return subprocess.Popen([*options, "-c", "copy", "-y", folder / f"{name}.flv"], stderr=log)


def verify_stream(driver, work, preset, width, reconnect=False):
    folder = work / preset
    folder.mkdir()
    with socket.socket() as free_port:
        free_port.bind(("127.0.0.1", 0))
        port = free_port.getsockname()[1]
    server = f"rtmp://127.0.0.1:{port}/live"
    receiver = receive(server, folder, "first", reconnect)
    test = None
    try:
        with (folder / "driver.log").open("w") as log:
            options = [driver, folder, server, f"--resolution={preset}", "--screens-ui-test"]
            if reconnect:
                options.append("--reconnect")
            test = subprocess.Popen(options, stdout=log, stderr=log)
            output = "first"
            if reconnect:
                deadline = time.monotonic() + 28
                while receiver.poll() is None and test.poll() is None and time.monotonic() < deadline:
                    time.sleep(0.1)
                if receiver.poll() == 0 and test.poll() is None:
                    output = "restored"
                    receiver = receive(server, folder, output, False)
            if test.wait(timeout=55):
                raise RuntimeError((folder / "driver.log").read_text())
        receiver.wait(timeout=8)
        info = subprocess.check_output([
            "ffprobe", "-v", "error", "-show_streams", "-of", "json", folder / f"{output}.flv",
        ])
        tracks = json.loads(info)["streams"]
        assert any(t.get("codec_name") == "h264" and t.get("width") == width for t in tracks)
        assert any(t.get("codec_name") == "aac" and t.get("channels") == 2 for t in tracks)
        print(f"Verified {preset} H.264/AAC ingest" + (" and reconnection." if reconnect else "."))
    finally:
        for process in [test, receiver]:
            if process is not None and process.poll() is None:
                process.terminate()
                process.wait(timeout=5)


def verify_youtube(driver, work):
    """Two streams in a row to a stand-in for YouTube, the first also to a second place. Nothing here makes a sound."""
    folder = work / "youtube"
    folder.mkdir()
    ports = []
    for _ in range(2):
        with socket.socket() as free_port:
            free_port.bind(("127.0.0.1", 0))
            ports.append(free_port.getsockname()[1])
    main, other = (f"rtmp://127.0.0.1:{port}/live" for port in ports)
    receiver = receive(main, folder, "first", False)
    second = receive(other, folder, "other", False)
    test = subprocess.Popen([driver, main, other, "--screens-ui-test"])
    try:
        while receiver.poll() is None and test.poll() is None:
            time.sleep(0.1)
        receiver = receive(main, folder, "second", False)
        if test.wait(timeout=120):
            raise RuntimeError("The YouTube check failed.")
        receiver.wait(timeout=8)
        second.wait(timeout=8)
        frames = subprocess.run(["ffprobe", "-v", "error", "-count_frames", "-select_streams", "v", "-show_entries", "stream=nb_read_frames,width",
                                 "-of", "csv=p=0", folder / "other.flv"], capture_output=True, text=True).stdout.strip()
        size = (folder / "other.flv").stat().st_size
        print("The second place received width, frames:", frames, "in", size, "bytes")
        assert frames and int(frames.split(",")[1]) >= 5, "The second place got the picture too."
    finally:
        for process in [test, receiver, second]:
            if process.poll() is None:
                process.terminate()
                process.wait(timeout=5)


def verify_auto_off(driver, work):
    """A mixer steps aside for videos that can be heard, and only those."""
    loud, silent = work / "loud.mp4", work / "silent.mp4"
    picture = ["ffmpeg", "-nostdin", "-v", "error", "-f", "lavfi", "-i", "testsrc=size=640x360:rate=30"]
    ending = ["-t", "4", "-pix_fmt", "yuv420p", "-c:v", "libx264"]
    subprocess.run([*picture, "-f", "lavfi", "-i", "sine=frequency=440:sample_rate=48000", *ending, "-c:a", "aac", loud], check=True)
    subprocess.run([*picture, *ending, silent], check=True)
    subprocess.run([driver, loud, silent, "--screens-ui-test"], check=True, timeout=90)


def main():
    with tempfile.TemporaryDirectory(prefix="screens-capture-check-") as directory:
        work = Path(directory)
        if "--silent" in sys.argv:
            verify_youtube(build_driver(work, "YouTubeChecks"), work)
            return
        build_app()
        verify_output_controls(build_driver(work, "OutputControlChecks"))
        subprocess.run([build_driver(work, "StreamSoundChecks"), "--screens-ui-test"], check=True, timeout=120)
        subprocess.run([build_driver(work, "AudienceSwitchChecks"), "--screens-ui-test"], check=True, timeout=60)
        driver = build_driver(work, "BroadcastChecks")
        if shutil.which("ffmpeg") and shutil.which("ffprobe"):
            verify_stream(driver, work, "720p", 1280, reconnect=True)
            verify_stream(driver, work, "1080p", 1920)
            verify_stream(driver, work, "4K", 3840)
            verify_youtube(build_driver(work, "YouTubeChecks"), work)
            verify_auto_off(build_driver(work, "AutoOffChecks"), work)
        else:
            subprocess.run([driver, work, "--screens-ui-test"], check=True)
            print("Recording passed. Install FFmpeg to run the optional local RTMP tests.")


if __name__ == "__main__":
    main()
