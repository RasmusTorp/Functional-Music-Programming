#!/usr/bin/env python3
"""Verify the mathematical model and its audible-event transport without sound."""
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

from serve import ROOT
from serve_math import DEFAULT, MathPlayer, handler_class


class MathExperimentChecks(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cabal=shutil.which("cabal") or str(Path.home()/".ghcup/bin/cabal")
        cls.binary=subprocess.check_output([cabal,"list-bin","exe:music-lab"],cwd=ROOT,text=True).strip()
        cls.player=MathPlayer(cls.binary)
        cls.server=ThreadingHTTPServer(("127.0.0.1",0),handler_class(cls.binary,cls.player))
        cls.base="http://127.0.0.1:"+str(cls.server.server_port)
        cls.thread=threading.Thread(target=cls.server.serve_forever,daemon=True)
        cls.thread.start()

    @classmethod
    def tearDownClass(cls):
        cls.player.stop();cls.server.shutdown();cls.server.server_close();cls.thread.join(timeout=2)

    def request(self,path,body=None,origin=None):
        request=Request(self.base+path,data=json.dumps(body).encode() if body is not None else None,
                        headers={"Content-Type":"application/json","Origin":origin or self.base})
        with urlopen(request,timeout=6) as response:
            return json.load(response)

    def model(self,**config):
        return self.request("/api/model",{"config":dict(DEFAULT,**config)})

    def test_three_rules_produce_the_same_kind_of_musical_model(self):
        for rule in ["sine","ramp","recurrence"]:
            model=self.model(source=rule)
            self.assertEqual(len(model["samples"]),8)
            self.assertEqual(len(model["original"]["notes"]),8)
            self.assertEqual(sum(edge["count"] for edge in model["original"]["network"]["edges"]),8)

    def test_pitch_transform_preserves_original(self):
        plain=self.model(transpose=0)
        shifted=self.model(transpose=7)
        self.assertEqual(plain["original"],shifted["original"])
        self.assertEqual([note["pitch"]+7 for note in plain["result"]["notes"]],
                         [note["pitch"] for note in shifted["result"]["notes"]])

    def test_reverse_and_duration_are_geometric_transformations(self):
        model=self.model(reverse=True,stretch=2)
        self.assertEqual([note["sourceIndex"] for note in model["result"]["notes"]],list(reversed(range(8))))
        self.assertEqual(model["result"]["span"],2)
        self.assertEqual([note["start"] for note in model["result"]["notes"]],[i/4 for i in range(8)])

    def test_harmony_has_two_independent_voice_walks(self):
        model=self.model(harmony=7)
        self.assertEqual(len(model["result"]["notes"]),16)
        self.assertEqual({note["voice"] for note in model["result"]["notes"]},{0,1})
        self.assertEqual(sum(edge["count"] for edge in model["result"]["network"]["edges"]),16)

    def test_duration_does_not_change_network_topology(self):
        original=self.model(stretch=1)["result"]["network"]
        longer=self.model(stretch=2)["result"]["network"]
        self.assertEqual(original,longer)

    def test_invalid_math_parameters_do_not_start_audio(self):
        with self.assertRaises(HTTPError) as error:
            self.model(samples=100000)
        self.assertEqual(error.exception.code,400)
        self.assertFalse(self.request("/api/status")["playing"])

    def test_foreign_origin_is_rejected(self):
        with self.assertRaises(HTTPError) as error:
            self.request("/api/model",{"config":DEFAULT},origin="https://example.invalid")
        self.assertEqual(error.exception.code,403)

    def test_musical_notes_reach_tidal_instrument_and_clock(self):
        # All OSC is received here, never by the user's audio engine.
        with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as sink:
            sink.bind(("127.0.0.1",0));sink.settimeout(0.2)
            try:
                self.request("/api/transport",{"action":"play","variant":"result","config":dict(DEFAULT,harmony=7),
                    "host":"127.0.0.1","port":sink.getsockname()[1]})
                deadline=time.monotonic()+4
                captured=False;status=None
                while time.monotonic()<deadline:
                    try:
                        packet,_=sink.recvfrom(65535)
                        captured=captured or (b"/dirt/play" in packet and b"musicLabTone" in packet)
                    except socket.timeout:
                        pass
                    status=self.request("/api/status")
                    if captured and status["cycle"] is not None:break
                self.assertTrue(captured,"Expected the mathematical note instrument in an OSC event")
                self.assertIsInstance(status["cycle"],(int,float))
            finally:
                self.assertFalse(self.request("/api/transport",{"action":"stop"})["playing"])


if __name__=="__main__":
    unittest.main(verbosity=2)
