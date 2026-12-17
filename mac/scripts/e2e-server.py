#!/usr/bin/env python3
"""A local file server for scripts/test-update-e2e.sh (127.0.0.1 only).

Serves <root>; a path starting with /cut/ sends the headers of the whole file but only half of its bytes, then
hangs up (an interrupted download). Writes the chosen port into <port-file>.
"""
import http.server
import os
import sys

root, port_file = sys.argv[1], sys.argv[2]


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=root, **k)

    def log_message(self, *a):
        pass

    def do_GET(self):
        if self.path.startswith("/cut/"):
            path = os.path.join(root, self.path[len("/cut/"):].lstrip("/"))
            try:
                with open(path, "rb") as f:
                    data = f.read()
            except OSError:
                self.send_error(404)
                return
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data[: len(data) // 2])
            self.wfile.flush()
            self.close_connection = True
            return
        super().do_GET()


srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
with open(port_file, "w") as f:
    f.write(str(srv.server_address[1]))
srv.serve_forever()
