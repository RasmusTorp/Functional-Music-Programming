#!/usr/bin/env python3
"""Local graph viewer and optional transport bridge. Standard library only."""
import argparse
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import threading
import time
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parent.parent
WEB = ROOT / "web"


def default_audio_host():
    try:
        route = subprocess.check_output(["ip", "route", "show", "default"], text=True)
        return route.split("via ", 1)[1].split()[0]
    except (OSError, subprocess.SubprocessError, IndexError):
        return "127.0.0.1"


class Player:
    def __init__(self, binary):
        self.binary = binary
        self.lock = threading.RLock()
        self.process = None
        self.log_file = None
        self.demo = None
        self.host = default_audio_host()
        self.port = 57200
        self.cycle = None
        self.clock_at = None
        self.connected = False

    def _read(self, process):
        for line in process.stdout:
            with self.lock:
                if self.log_file and not self.log_file.closed:
                    self.log_file.write(line)
                    self.log_file.flush()
                if process is not self.process:
                    continue
                if "Connected to SuperDirt" in line:
                    self.connected = True
                marker = line.find("@musiclab ")
                if marker >= 0:
                    try:
                        self.cycle = float(json.loads(line[marker + 10:])["cycle"])
                        self.clock_at = time.monotonic()
                    except (ValueError, KeyError, TypeError):
                        pass
        process.stdout.close()

    def _send(self, text):
        if self.process and self.process.poll() is None:
            self.process.stdin.write(text + "\n")
            self.process.stdin.flush()

    def play(self, demo, host, port):
        if demo not in {str(i) for i in range(1, 7)}:
            raise ValueError("Select one of the six music examples.")
        if not isinstance(host, str) or not re.fullmatch(r"[a-zA-Z0-9.:-]{1,253}", host):
            raise ValueError("Enter a valid SuperDirt host.")
        if isinstance(port, bool) or not isinstance(port, int) or not 1 <= port <= 65535:
            raise ValueError("Enter a UDP port between 1 and 65535.")
        with self.lock:
            if (not self.process or self.process.poll() is not None
                    or (host, port) != (self.host, self.port)):
                self.stop()
                self.host, self.port = host, port
                logs = ROOT / "output"
                logs.mkdir(exist_ok=True)
                self.log_file = (logs / "visualization-player.log").open("a", encoding="utf-8")
                self.process = subprocess.Popen(
                    [self.binary, "--play", host, str(port)], cwd=ROOT,
                    stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT, text=True, bufsize=1)
                self.cycle, self.clock_at, self.connected = None, None, False
                threading.Thread(target=self._read, args=(self.process,), daemon=True).start()
            self.demo = demo
            self._send(demo)
            self._send("clock")
        return self.status()

    def stop(self):
        with self.lock:
            process = self.process
            if process and process.poll() is None:
                try:
                    self._send("q")
                    process.wait(timeout=3)
                except (subprocess.TimeoutExpired, BrokenPipeError, OSError):
                    process.terminate()
                    try:
                        process.wait(timeout=2)
                    except subprocess.TimeoutExpired:
                        process.kill()
                        process.wait()
            if process and process.stdin:
                process.stdin.close()
            self.process = None
            self.demo = None
            self.cycle = self.clock_at = None
            self.connected = False
            if self.log_file:
                self.log_file.close()
                self.log_file = None

    def status(self):
        with self.lock:
            playing = bool(self.process and self.process.poll() is None)
            if playing:
                try:
                    self._send("clock")
                except (BrokenPipeError, OSError):
                    playing = False
            return {
                "playing": playing, "demo": self.demo if playing else None,
                "host": self.host, "port": self.port,
                "connected": self.connected if playing else False,
                "cycle": self.cycle if playing else None,
                "clockAge": time.monotonic() - self.clock_at if self.clock_at else None,
                "cps": 0.5,
            }


def handler_class(demos, player):
    class Handler(SimpleHTTPRequestHandler):
        def __init__(self, *args, **kwargs):
            super().__init__(*args, directory=str(WEB), **kwargs)

        def log_message(self, fmt, *args):
            if not self.path.startswith("/api/status"):
                super().log_message(fmt, *args)

        def send_json(self, data, status=200):
            payload = json.dumps(data).encode()
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

        def do_GET(self):
            path = urlsplit(self.path).path
            if path == "/api/demos":
                self.send_json(demos)
            elif path == "/api/status":
                self.send_json(player.status())
            elif path.startswith("/api/"):
                self.send_json({"error": "Unknown endpoint."}, 404)
            else:
                super().do_GET()

        def do_POST(self):
            origin = self.headers.get("Origin")
            if origin and origin not in {f"http://127.0.0.1:{self.server.server_port}", f"http://localhost:{self.server.server_port}"}:
                self.send_json({"error": "Use this app from its local address."}, 403)
                return
            if urlsplit(self.path).path != "/api/transport":
                self.send_json({"error": "Unknown endpoint."}, 404)
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if not 0 < length <= 4096:
                    raise ValueError("Invalid request size.")
                body = json.loads(self.rfile.read(length))
                if not isinstance(body, dict):
                    raise ValueError("Expected an object.")
                if body.get("action") == "play":
                    result = player.play(str(body.get("demo", "")), body.get("host"), body.get("port"))
                elif body.get("action") == "stop":
                    player.stop()
                    result = player.status()
                else:
                    raise ValueError("Choose play or stop.")
                self.send_json(result)
            except (ValueError, TypeError, json.JSONDecodeError) as error:
                self.send_json({"error": str(error)}, 400)
            except OSError as error:
                self.send_json({"error": "Playback could not start: " + str(error)}, 500)
    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--check", action="store_true", help="Validate graph export and exit.")
    args = parser.parse_args()
    os.environ["PATH"] = str(Path.home() / ".ghcup" / "bin") + os.pathsep + os.environ.get("PATH", "")
    cabal = shutil.which("cabal")
    if not cabal:
        raise SystemExit("Cabal not found. In Ubuntu 22.04 run: source /root/.ghcup/env")
    subprocess.run([cabal, "build", "music-lab"], cwd=ROOT, check=True)
    binary = subprocess.check_output([cabal, "list-bin", "exe:music-lab"], cwd=ROOT, text=True).strip()
    demos = json.loads(subprocess.check_output([binary, "--graph-json"], cwd=ROOT, text=True))
    if len(demos.get("demos", [])) != 6:
        raise SystemExit("The Haskell graph export did not contain six demos.")
    if args.check:
        for demo in demos["demos"]:
            graph = demo["graph"]
            ids = {node["id"] for node in graph["nodes"]}
            assert len(ids) == len(graph["nodes"]), "Duplicate node ID"
            assert graph["root"] in ids, "Missing output"
            assert all(edge["from"] in ids and edge["to"] in ids for edge in graph["edges"])
            for node in graph["nodes"]:
                assert all(0 <= event["start"] < event["end"] <= 1 for event in node["events"])
            print(f"PASS demo {demo['id']}: {len(ids)} nodes, {len(graph['edges'])} edges")
        return
    player = Player(binary)
    server = ThreadingHTTPServer(("127.0.0.1", args.port), handler_class(demos, player))
    print(f"\nMusic lab: http://localhost:{args.port}", flush=True)
    print("Visual preview works without SuperCollider. Enable audio to use SuperDirt.", flush=True)
    print("Ctrl+C stops this server and its player.", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        player.stop()
        server.server_close()


if __name__ == "__main__":
    main()
