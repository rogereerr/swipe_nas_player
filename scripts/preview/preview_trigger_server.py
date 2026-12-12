#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Tiny HTTP trigger service for swipe_nas_player preview generation.

Deploy this on your NAS (or any machine that can see the media files). The app
calls POST /generate when it detects missing previews; this service maps the
WebDAV path to a local folder and runs gen_preview_big.sh in the background.

Endpoints:
  GET  /ping      -> {"status":"ok"} reachability check
  POST /generate  JSON {"path": "<webdav path>", "token": "<your token>"}

Configuration is entirely via environment variables — no address, token, or
path is hardcoded. Set them to match your own setup before starting:

  SWIPE_TOKEN          shared secret the app must send (required)
  SWIPE_GEN_SCRIPT     absolute path to gen_preview_big.sh (required)
  SWIPE_LOG_DIR        directory for logs (default: ~/.swipe-preview)
  SWIPE_PORT           listening port you choose (required)

Example:
  SWIPE_TOKEN='my-secret' \
  SWIPE_GEN_SCRIPT='/volume1/scripts/gen_preview_big.sh' \
  SWIPE_LOG_DIR='/volume1/scripts/logs' \
  nohup python3 preview_trigger_server.py > trigger_server.log 2>&1 &
"""
import glob
import json
import os
import re
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote

TOKEN = os.environ.get("SWIPE_TOKEN", "")
GEN_SCRIPT = os.environ.get("SWIPE_GEN_SCRIPT", "")
LOG_DIR = os.environ.get("SWIPE_LOG_DIR", os.path.expanduser("~/.swipe-preview"))
PORT = int(os.environ.get("SWIPE_PORT", "0"))  # 0 = must be set by the deployer

# WebDAV share name -> candidate volume roots (resolved dynamically via glob).
SHARE_RE = re.compile(r"^/([A-Za-z0-9_\u4e00-\u9fff]+)(/.*)?$")


def resolve_nas_path(webdav_path):
    """Map a WebDAV path like /qd5/downloads to /volume6/qd5/downloads.

    If SWIPE_VOLUMES is set (comma-separated roots, e.g. /volume1,/volume2),
    only those roots are searched. Otherwise /volume* is used (Synology).
    """
    path = unquote(webdav_path.split("?")[0])
    m = SHARE_RE.match(path)
    if not m:
        return None
    share, rest = m.group(1), (m.group(2) or "")
    volumes = os.environ.get("SWIPE_VOLUMES", "")
    roots = []
    if volumes:
        for v in volumes.split(","):
            candidate = os.path.join(v.strip(), share)
            if os.path.isdir(candidate):
                roots.append(candidate)
    else:
        roots = [d for d in glob.glob("/volume*/%s" % share) if os.path.isdir(d)]
    if not roots:
        return None
    base = roots[0]
    target = os.path.normpath(base + rest)
    if not (target == base or target.startswith(base + os.sep)):
        return None
    if not os.path.isdir(target):
        return None
    return target


def start_generation(path):
    log = os.path.join(LOG_DIR, "trigger_%s.log" % os.path.basename(path))
    with open(log, "ab") as out:
        subprocess.Popen(
            ["bash", GEN_SCRIPT, path],
            stdout=out,
            stderr=subprocess.STDOUT,
            start_new_session=True,
        )
    return log


class Handler(BaseHTTPRequestHandler):
    def _reply(self, code, obj):
        body = json.dumps(obj).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        pass

    def do_GET(self):
        if self.path.startswith("/ping"):
            self._reply(200, {"status": "ok", "service": "preview-trigger"})
        else:
            self._reply(404, {"error": "not found"})

    def do_POST(self):
        if self.path != "/generate":
            self._reply(404, {"error": "not found"})
            return
        try:
            length = int(self.headers.get("Content-Length", "0"))
            data = json.loads(self.rfile.read(length).decode("utf-8"))
        except Exception as exc:
            self._reply(400, {"error": "bad json: %s" % exc})
            return
        if not TOKEN or data.get("token") != TOKEN:
            self._reply(401, {"error": "invalid token"})
            return
        webdav_path = data.get("path", "")
        target = resolve_nas_path(webdav_path)
        if not target:
            self._reply(400, {"error": "cannot resolve path: %s" % webdav_path})
            return
        if not GEN_SCRIPT or not os.path.isfile(GEN_SCRIPT):
            self._reply(500, {"error": "gen script not configured"})
            return
        log = start_generation(target)
        self._reply(200, {"status": "started", "nas_path": target, "log": log})


if __name__ == "__main__":
    if not PORT:
        raise SystemExit("SWIPE_PORT must be set to the port you chose")
    os.makedirs(LOG_DIR, exist_ok=True)
    server = ThreadingHTTPServer(("0.0.0.0", PORT), Handler)
    server.serve_forever()
