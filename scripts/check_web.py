#!/usr/bin/env python3
"""Integration checks: real Haskell export, local HTTP API, and silent OSC sink."""
import json
from pathlib import Path
import shutil
import socket
import subprocess
import threading
import time
import unittest
from urllib.error import HTTPError
from urllib.request import Request, urlopen
from http.server import ThreadingHTTPServer

from serve import ROOT, Player, handler_class


class VisualizationChecks(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cabal = shutil.which("cabal") or str(Path.home() / ".ghcup/bin/cabal")
        cls.binary = subprocess.check_output([cabal, "list-bin", "exe:music-lab"], cwd=ROOT, text=True).strip()
        cls.data = json.loads(subprocess.check_output([cls.binary, "--graph-json"], text=True))
        cls.player = Player(cls.binary)
        cls.server = ThreadingHTTPServer(("127.0.0.1", 0), handler_class(cls.data, cls.player))
        cls.base = "http://127.0.0.1:" + str(cls.server.server_port)
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.player.stop()
        cls.server.shutdown()
        cls.server.server_close()
        cls.thread.join(timeout=2)

    def request(self, path, body=None, origin=None):
        request = Request(self.base + path,
                          data=json.dumps(body).encode() if body is not None else None,
                          headers={"Content-Type": "application/json", "Origin": origin or self.base})
        with urlopen(request, timeout=5) as response:
            return json.load(response)

    def test_graphs_have_expected_output_events(self):
        demos = self.request("/api/demos")["demos"]
        expected = [2, 4, 6, 4, 16, 8]
        self.assertEqual(len(demos), 6)
        for demo, count in zip(demos, expected):
            root = next(node for node in demo["graph"]["nodes"] if node["id"] == demo["graph"]["root"])
            self.assertEqual(len(root["events"]), count)

    def test_shared_source_has_two_consumers(self):
        demo = self.request("/api/demos")["demos"][2]
        source = next(node for node in demo["graph"]["nodes"] if node["kind"] == "source")
        consumers = [edge["to"] for edge in demo["graph"]["edges"] if edge["from"] == source["id"]]
        self.assertEqual(len(set(consumers)), 2)

    def test_static_interface_is_served(self):
        with urlopen(self.base + "/", timeout=5) as response:
            self.assertEqual(response.status, 200)
            self.assertIn(b'id="graph-viewport"', response.read())

    def test_invalid_port_is_rejected(self):
        with self.assertRaises(HTTPError) as error:
            self.request("/api/transport", {"action": "play", "demo": "1", "host": "127.0.0.1", "port": 0})
        self.assertEqual(error.exception.code, 400)
        self.assertFalse(self.request("/api/status")["playing"])

    def test_foreign_origin_cannot_start_playback(self):
        with self.assertRaises(HTTPError) as error:
            self.request("/api/transport", {"action": "stop"}, origin="https://example.invalid")
        self.assertEqual(error.exception.code, 403)

    def test_real_player_clock_and_silent_osc_delivery(self):
        # Our UDP socket receives the packets, so no audio engine is triggered.
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as sink:
            sink.bind(("127.0.0.1", 0))
            sink.settimeout(0.2)
            try:
                self.request("/api/transport", {
                    "action": "play", "demo": "1", "host": "127.0.0.1", "port": sink.getsockname()[1]})
                deadline = time.monotonic() + 4
                received_play = False
                status = None
                while time.monotonic() < deadline:
                    try:
                        packet, _ = sink.recvfrom(65535)
                        received_play = received_play or b"/dirt/play" in packet
                    except socket.timeout:
                        pass
                    status = self.request("/api/status")
                    if received_play and status["cycle"] is not None:
                        break
                self.assertTrue(received_play, "Expected a timed OSC /dirt/play packet")
                self.assertTrue(status["playing"])
                self.assertIsInstance(status["cycle"], (int, float))
                first_cycle = status["cycle"]
                deadline = time.monotonic() + 2
                while time.monotonic() < deadline:
                    time.sleep(0.05)
                    status = self.request("/api/status")
                    if status["cycle"] > first_cycle:
                        break
                self.assertGreater(status["cycle"], first_cycle)
            finally:
                stopped = self.request("/api/transport", {"action": "stop"})
                self.assertFalse(stopped["playing"])


if __name__ == "__main__":
    unittest.main(verbosity=2)
