#!/usr/bin/env python3
"""Mathematical music experiment: three views, one Haskell event model."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import threading
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import urlsplit

from serve import ROOT, Player

WEB = ROOT / "web" / "math"
DEFAULT = {"source": "sine", "samples": 8, "turns": 1, "transpose": 7,
           "reverse": False, "stretch": 1, "harmony": 0}


def config_args(config):
    if not isinstance(config, dict):
        raise ValueError("Choose the mathematical rule and musical operations.")
    merged = dict(DEFAULT, **config)
    if not isinstance(merged["reverse"], bool):
        raise ValueError("Reverse must be true or false.")
    for key in ["samples", "turns", "transpose", "harmony"]:
        if type(merged[key]) is not int:
            raise ValueError(key + " must be an integer.")
    if type(merged["stretch"]) not in (int, float):
        raise ValueError("Duration must be a number.")
    return [str(merged["source"]), str(merged["samples"]), str(merged["turns"]),
            str(merged["transpose"]), "1" if merged["reverse"] else "0",
            str(merged["stretch"]), str(merged["harmony"])]


def model_for(binary, config):
    try:
        result = subprocess.run([binary, "--math-json"] + config_args(config),
                                cwd=ROOT, text=True, capture_output=True, timeout=5, check=True)
        return json.loads(result.stdout)
    except subprocess.CalledProcessError as error:
        raise ValueError(error.stdout.strip() or "Invalid experiment parameters.") from error


class MathPlayer(Player):
    def play_math(self, config, variant, host, port):
        if variant not in ["original", "result"]:
            raise ValueError("Choose original or result.")
        # Validate the complete request before starting any playback process.
        model_for(self.binary, config)
        if not isinstance(host, str) or len(host) > 253 or not host or any(char.isspace() for char in host):
            raise ValueError("Enter a SuperDirt host.")
        if type(port) is not int or not 1 <= port <= 65535:
            raise ValueError("Enter a UDP port between 1 and 65535.")
        with self.lock:
            self.stop()
            self.host, self.port = host, port
            logs = ROOT / "output"
            logs.mkdir(exist_ok=True)
            self.log_file = (logs / "math-player.log").open("a", encoding="utf-8")
            self.process = subprocess.Popen(
                [self.binary, "--play", host, str(port)], cwd=ROOT,
                stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT, text=True, bufsize=1)
            threading.Thread(target=self._read, args=(self.process,), daemon=True).start()
            self.demo = variant
            self._send("math " + " ".join(config_args(config)) + " " + variant)
            self._send("clock")
        return self.status()


def handler_class(binary, player):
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
            if path == "/api/model":
                self.send_json(model_for(binary, DEFAULT))
            elif path == "/api/status":
                self.send_json(player.status())
            elif path.startswith("/api/"):
                self.send_json({"error": "Unknown endpoint."}, 404)
            else:
                super().do_GET()

        def do_POST(self):
            origin = self.headers.get("Origin")
            if origin and origin not in {
                    f"http://localhost:{self.server.server_port}", f"http://127.0.0.1:{self.server.server_port}"}:
                self.send_json({"error": "Open this experiment at its local address."}, 403)
                return
            try:
                length = int(self.headers.get("Content-Length", "0"))
                if not 0 < length <= 8192:
                    raise ValueError("Invalid request size.")
                body = json.loads(self.rfile.read(length))
                if not isinstance(body, dict):
                    raise ValueError("Expected a request object.")
                if self.path == "/api/model":
                    response = model_for(binary, body.get("config", {}))
                elif self.path == "/api/transport" and body.get("action") == "play":
                    response = player.play_math(body.get("config", {}), body.get("variant"),
                                                body.get("host"), body.get("port"))
                elif self.path == "/api/transport" and body.get("action") == "stop":
                    player.stop()
                    response = player.status()
                else:
                    raise ValueError("Choose a model update, play, or stop.")
                self.send_json(response)
            except (ValueError, TypeError) as error:
                self.send_json({"error": str(error)}, 400)
            except (OSError, subprocess.TimeoutExpired) as error:
                self.send_json({"error": str(error)}, 500)
    return Handler


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, default=8766)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    os.environ["PATH"] = str(Path.home() / ".ghcup/bin") + os.pathsep + os.environ.get("PATH", "")
    cabal = shutil.which("cabal")
    if not cabal:
        raise SystemExit("Run this in the configured Ubuntu 22.04 WSL environment.")
    subprocess.run([cabal, "build", "music-lab"], cwd=ROOT, check=True)
    binary = subprocess.check_output([cabal, "list-bin", "exe:music-lab"], cwd=ROOT, text=True).strip()
    if args.check:
        for rule in ["sine", "ramp", "recurrence"]:
            model = model_for(binary, dict(DEFAULT, source=rule, reverse=True, stretch=2, harmony=7))
            assert len(model["original"]["notes"]) == 8
            assert len(model["result"]["notes"]) == 16
            assert model["result"]["span"] == 2
            assert sum(edge["count"] for edge in model["result"]["network"]["edges"]) == 16
            print("PASS", rule, ": function -> notes -> operations -> note network")
        return
    player = MathPlayer(binary)
    server = ThreadingHTTPServer(("127.0.0.1", args.port), handler_class(binary, player))
    print(f"\nMathematical music lab: http://localhost:{args.port}", flush=True)
    print("Browser synth plays immediately. SuperCollider is optional.", flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        player.stop()
        server.server_close()


if __name__ == "__main__":
    main()
