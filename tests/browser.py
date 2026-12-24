"""Check declarative rules with a temporary profile and a loopback-only HTTP server."""
import http.server
import subprocess
import tempfile
import threading
import time

seen = set()

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        seen.add(self.path)
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.end_headers()
        if self.path == "/":
            for host in ["blocked.test", "sub.blocked.test", "allowed.test"]:
                self.wfile.write(f'<iframe src="http://{host}:{server.server_port}/{host}"></iframe>'.encode())

with tempfile.TemporaryDirectory() as temp, http.server.ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    extension=temp+"/extension"
    subprocess.run(["build/policy-test",extension],check=True)
    for enabled in [False, True]:
        seen.clear()
        args=["/Applications/Brave Browser.app/Contents/MacOS/Brave Browser",
              "--headless=new","--no-first-run","--no-default-browser-check","--disable-background-networking",
              "--user-data-dir="+temp+"/profile"+str(enabled),"--host-resolver-rules=MAP *.test 127.0.0.1"]
        if enabled:
            args.extend(["--load-extension="+extension,"--disable-extensions-except="+extension])
        with subprocess.Popen(args+[f"http://127.0.0.1:{server.server_port}/"],stderr=subprocess.DEVNULL) as browser:
            try:
                time.sleep(4)
                print(enabled,seen)
                assert "/allowed.test" in seen
                for name in ["/blocked.test","/sub.blocked.test"]:
                    assert (name in seen) != enabled
            finally:
                browser.terminate()
                try: browser.wait(timeout=4)
                except subprocess.TimeoutExpired: browser.kill()
