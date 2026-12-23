"""The trap pages and those of bench/background/pages on 127.0.0.1:18233, for a real browser. Each page sends the result
of its own check here five times a second; GET /check returns the last one."""

from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent
FOLDERS = [ROOT / "pages", ROOT.parent / "night" / "traps"]
REPORT = b"<script>setInterval(()=>navigator.sendBeacon('/check',JSON.stringify(window.__check?window.__check():{})),200)</script>"
last = b"{}"


class Page(BaseHTTPRequestHandler):
    def do_GET(self):
        name = self.path.split("?")[0].strip("/")
        if name == "check":
            return self.reply(last, "application/json")
        file = next((f / name for f in FOLDERS if name and "/" not in name and (f / name).is_file()), None)
        if file is None:
            return self.send_error(404)
        html = file.suffix == ".html"
        self.reply(file.read_bytes() + (REPORT if html else b""), "text/html; charset=utf-8" if html else "text/css")

    def do_POST(self):
        global last
        last = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        self.reply(b"", "text/plain")

    def reply(self, body, kind):
        self.send_response(200)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


ThreadingHTTPServer(("127.0.0.1", 18233), Page).serve_forever()
