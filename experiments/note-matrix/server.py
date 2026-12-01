#!/usr/bin/env python3
"""Run from WSL: python3 experiments/note-matrix/server.py"""
import json, os, pathlib, subprocess, shutil, argparse, errno
from http.server import ThreadingHTTPServer, SimpleHTTPRequestHandler
from urllib.parse import urlsplit, parse_qs
ROOT = pathlib.Path(__file__).resolve().parent
os.environ["PATH"] = str(pathlib.Path.home()/".ghcup/bin") + os.pathsep + os.environ["PATH"]
BUILD = ROOT/"build"
def compile_haskell():
    BUILD.mkdir(exist_ok=True)
    ghc = shutil.which("ghc")
    if not ghc: raise SystemExit("GHC is required. Run in your configured WSL terminal.")
    version = subprocess.check_output([ghc,"--numeric-version"],text=True).strip()
    db = pathlib.Path.home()/f".local/state/cabal/store/ghc-{version}/package.db"
    flags = ["-O0","-i"+str(ROOT/"haskell"),"-outputdir",str(BUILD)]
    if db.exists(): flags += ["-package-db",str(db)]
    flags += ["-package","tidal","-package","random"]
    subprocess.run([ghc,*flags,str(ROOT/"haskell/Main.hs"),"-o",str(BUILD/"matrix-music")],check=True)
class Handler(SimpleHTTPRequestHandler):
    def __init__(self,*a,**kw): super().__init__(*a,directory=str(ROOT/"web"),**kw)
    def do_GET(self):
        parsed=urlsplit(self.path)
        if parsed.path!="/api/model": return super().do_GET()
        query=parse_qs(parsed.query,keep_blank_values=True)
        keys=["source","mode","seed","limit","transpose","matrix"]
        defaults=["jingle","position","42","0","0","-"]
        args=[query.get(k,[d])[0] for k,d in zip(keys,defaults)]
        try:
            result=subprocess.run([str(BUILD/"matrix-music"),*args],capture_output=True,text=True,timeout=5)
            if result.returncode: raise ValueError(result.stderr.strip())
            body=result.stdout.encode(); status=200
        except (ValueError,subprocess.TimeoutExpired) as exc:
            body=json.dumps({"error":str(exc)}).encode(); status=400
        self.send_response(status); self.send_header("Content-Type","application/json")
        self.send_header("Cache-Control","no-store");self.end_headers();self.wfile.write(body)
if __name__=="__main__":
    parser=argparse.ArgumentParser();parser.add_argument("--port",type=int,default=8767);parser.add_argument("--check",action="store_true");args=parser.parse_args()
    compile_haskell()
    if args.check:
        import sys
        ghc=shutil.which("ghc")
        version=subprocess.check_output([ghc,"--numeric-version"],text=True).strip()
        db=pathlib.Path.home()/f".local/state/cabal/store/ghc-{version}/package.db"
        flags=["-O0","-i"+str(ROOT/"haskell"),"-outputdir",str(BUILD/"checks")]
        if db.exists(): flags += ["-package-db",str(db)]
        subprocess.run([ghc,*flags,"-package","tidal","-package","random",str(ROOT/"haskell/Checks.hs"),"-o",str(BUILD/"checks-run")],check=True)
        sys.exit(subprocess.run([str(BUILD/"checks-run")]).returncode)
    try:
        server = ThreadingHTTPServer(("127.0.0.1",args.port),Handler)
    except OSError as exc:
        if exc.errno != errno.EADDRINUSE:
            raise
        raise SystemExit(
            f"Port {args.port} is already in use. If the note matrix is already running, "
            f"open http://localhost:{args.port}/ in your browser.\n"
            f"To run another instance, use: python3 experiments/note-matrix/server.py --port {args.port + 1}"
        ) from None
    print(f"Note matrix: http://localhost:{args.port}/",flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nNote matrix stopped.")
    finally:
        server.server_close()
