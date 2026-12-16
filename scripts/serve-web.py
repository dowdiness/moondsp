"""Serve the root browser harness with the live editor's isolation policy."""

import sys
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer


class IsolatedHandler(SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Cross-Origin-Opener-Policy", "same-origin")
        self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        super().end_headers()


with ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), IsolatedHandler) as server:
    server.serve_forever()
