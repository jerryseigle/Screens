#!/usr/bin/env python3
"""Call Screens commands from a terminal, for manual testing.

Screens must be open on this Mac with its command server running (it starts with the app).

  python3 Tests/Manual/screens.py get_service_playback
  python3 Tests/Manual/screens.py create_timer '{"name": "Test", "kind": "countdown", "duration_seconds": 60}'
  python3 Tests/Manual/screens.py --list timer          commands whose name or description mentions "timer"
  python3 Tests/Manual/screens.py --describe start_timer  a command's inputs
  python3 Tests/Manual/screens.py --screenshot T-07     saves build/test-screenshots/T-07.png

A command prints its full JSON answer. A refused command prints "ERROR:" and its reason, and exits with 1.
Set SCREENS_SOCKET to use a different socket path.
"""
import json
import os
import socket
import subprocess
import sys


def socket_path():
    if os.environ.get("SCREENS_SOCKET"):
        return os.environ["SCREENS_SOCKET"]
    # Screens listens in the per-user temporary folder, which a terminal's TMPDIR may not point at.
    try:
        temp = subprocess.run(["getconf", "DARWIN_USER_TEMP_DIR"], capture_output=True, text=True, check=True).stdout.strip()
    except (OSError, subprocess.CalledProcessError):
        temp = os.environ.get("TMPDIR", "/tmp")
    return os.path.join(temp, "screens-mcp", "control.sock")


class Screens:
    def __init__(self):
        path = socket_path()
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        try:
            self.sock.connect(path)
        except OSError as error:
            sys.exit(f"ERROR: cannot reach Screens at {path} ({error}). Open Screens first.")
        self.stream = self.sock.makefile("rw")
        self.next_id = 1
        self.request("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                    "clientInfo": {"name": "manual-test", "version": "1"}})
        self.notify("notifications/initialized")

    def notify(self, method):
        self.stream.write(json.dumps({"jsonrpc": "2.0", "method": method}) + "\n")
        self.stream.flush()

    def request(self, method, params):
        self.next_id += 1
        self.stream.write(json.dumps({"jsonrpc": "2.0", "id": self.next_id, "method": method, "params": params}) + "\n")
        self.stream.flush()
        return json.loads(self.stream.readline())

    def tools(self):
        return self.request("tools/list", {})["result"]["tools"]

    def call(self, name, arguments):
        reply = self.request("tools/call", {"name": name, "arguments": arguments})
        if "error" in reply:
            return False, reply["error"].get("message", reply["error"])
        result = reply.get("result", {})
        if result.get("isError"):
            return False, " ".join(part.get("text", "") for part in result.get("content", []))
        return True, result.get("structuredContent", result)


def main(args):
    if not args or args[0] in ("-h", "--help"):
        print(__doc__)
        return 0
    if args[0] == "--screenshot":
        name = args[1] if len(args) > 1 else "screen"
        folder = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "build", "test-screenshots")
        os.makedirs(folder, exist_ok=True)
        target = os.path.normpath(os.path.join(folder, name + ".png"))
        subprocess.run(["screencapture", "-x", target], check=True)
        print(target)
        return 0
    screens = Screens()
    if args[0] == "--list":
        needle = args[1].lower() if len(args) > 1 else ""
        for tool in sorted(screens.tools(), key=lambda t: t["name"]):
            if needle in tool["name"].lower() or needle in tool["description"].lower():
                print(f'{tool["name"]}: {tool["description"]}')
        return 0
    if args[0] == "--describe":
        match = [t for t in screens.tools() if t["name"] == args[1]]
        if not match:
            print(f"ERROR: no command named {args[1]}")
            return 1
        print(match[0]["description"])
        print(json.dumps(match[0].get("inputSchema", {}), indent=2))
        return 0
    try:
        arguments = json.loads(args[1]) if len(args) > 1 else {}
    except json.JSONDecodeError as error:
        print(f"ERROR: the inputs are not valid JSON ({error}).")
        return 1
    ok, answer = screens.call(args[0], arguments)
    if not ok:
        print("ERROR: " + str(answer))
        return 1
    print(json.dumps(answer, indent=2, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
