"""A tiny LAN sync server, so the phone's logs land here without a share sheet.

The phone finds this over Bonjour and posts the same payload the share sheet builds,
which is a *complete* dump of everything it has recorded. That's the design decision the
rest of this file leans on: a full-state upload means the server never merges, never
resolves a conflict, and never needs to know what changed. It overwrites one file.

``logs/latest.json`` is that file. It stays a single file on purpose - dated snapshots of
a full dump grow quadratically, and git already keeps history better than a folder of
near-identical copies.

The server also answers ``GET /plan.json``, so catalog edits can reach the phone without
an Xcode rebuild.

Run it with ``plan serve``. Nothing here is exposed beyond the local network, but a shared
token is still required, because "only my wifi" includes every device on my wifi.
"""

from __future__ import annotations

import json
import os
import secrets
import shutil
import subprocess
import threading
from datetime import UTC, datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

SERVICE_TYPE = "_fitnesslog._tcp"
SERVICE_NAME = "FitnessTrainer"
DEFAULT_PORT = 8787

# One dump is a few KB; a hundred times that is still nothing, and the cap means a
# misbehaving client can't fill the disk.
MAX_UPLOAD_BYTES = 8 * 1024 * 1024

TOKEN_FILE = "sync-token.txt"


def token_path(root: Path) -> Path:
    return root / "logs" / TOKEN_FILE


def read_or_create_token(root: Path) -> str:
    """The shared secret, generated once and kept out of git.

    Not defence in depth — it's one static token on a home network. It exists so that a
    stray device, or something curious on the guest VLAN, can't overwrite the log file.
    """
    path = token_path(root)
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists():
        token = path.read_text(encoding="utf-8").strip()
        if token:
            return token
    token = secrets.token_urlsafe(24)
    path.write_text(token + "\n", encoding="utf-8")
    path.chmod(0o600)
    return token


def _write_atomically(target: Path, payload: bytes) -> None:
    """Write via a temp file and rename, so a half-received upload can't truncate the
    only copy of the logs."""
    target.parent.mkdir(parents=True, exist_ok=True)
    staging = target.with_suffix(target.suffix + ".partial")
    staging.write_bytes(payload)
    staging.replace(target)


def store_upload(root: Path, payload: bytes) -> dict:
    """Validate and store one upload. Returns a small summary for the response."""
    if len(payload) > MAX_UPLOAD_BYTES:
        raise ValueError(f"payload is {len(payload)} bytes, over the {MAX_UPLOAD_BYTES} cap")

    try:
        parsed = json.loads(payload)
    except json.JSONDecodeError as exc:
        raise ValueError(f"not JSON: {exc}") from exc
    if not isinstance(parsed, dict) or "sessions" not in parsed:
        raise ValueError("not a log export (no 'sessions' key)")

    target = root / "logs" / "latest.json"
    # Keep the previous copy until the new one is safely down. One generation is enough:
    # the phone is the source of truth, so this only guards against a bad write here.
    if target.exists():
        shutil.copy2(target, target.with_suffix(".json.previous"))
    _write_atomically(target, payload)

    return {
        "stored": str(target.name),
        "bytes": len(payload),
        "sessions": len(parsed.get("sessions", [])),
        "sleep": len(parsed.get("sleep", [])),
        "receivedAt": datetime.now(UTC).isoformat(timespec="seconds"),
    }


class SyncHandler(BaseHTTPRequestHandler):
    """Two routes: take the logs, hand back the plan."""

    server_version = "FitnessTrainerSync/1"
    root: Path
    token: str

    def _authorised(self) -> bool:
        return secrets.compare_digest(self.headers.get("X-Sync-Token", ""), self.token)

    def _respond(
        self, code: int, body: dict | bytes, content_type: str = "application/json"
    ) -> None:
        payload = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    def do_GET(self) -> None:  # noqa: N802 - BaseHTTPRequestHandler's naming
        if self.path == "/health":
            self._respond(200, {"ok": True, "service": SERVICE_NAME})
            return
        if not self._authorised():
            self._respond(401, {"error": "bad or missing X-Sync-Token"})
            return
        if self.path in ("/plan.json", "/plan"):
            plan = self.root / "ios" / "FitnessTrainer" / "Resources" / "plan.json"
            if not plan.exists():
                self._respond(404, {"error": "plan.json not built — run `plan export`"})
                return
            self._respond(200, plan.read_bytes())
            return
        self._respond(404, {"error": f"no route {self.path}"})

    def do_POST(self) -> None:  # noqa: N802
        if not self._authorised():
            self._respond(401, {"error": "bad or missing X-Sync-Token"})
            return
        if self.path not in ("/logs", "/logs/"):
            self._respond(404, {"error": f"no route {self.path}"})
            return

        length = int(self.headers.get("Content-Length") or 0)
        if length <= 0:
            self._respond(400, {"error": "empty body"})
            return
        if length > MAX_UPLOAD_BYTES:
            self._respond(413, {"error": "too large"})
            return

        try:
            summary = store_upload(self.root, self.rfile.read(length))
        except ValueError as exc:
            self._respond(400, {"error": str(exc)})
            return
        self._respond(200, summary)

    def log_message(self, fmt: str, *args) -> None:
        # One tidy line per request instead of the default's stderr noise.
        print(f"  {self.address_string()}  {fmt % args}")


def advertise(port: int) -> subprocess.Popen | None:
    """Publish the service over Bonjour using the `dns-sd` that ships with macOS.

    Bonjour rather than a hard-coded address: the Mac's IP moves with DHCP, and browsing
    for the service doubles as the "am I at home" test — if it resolves, the phone is on
    the same network, which is the actual condition we care about. Reading the wifi SSID
    would need precise-location permission to answer the same question worse.
    """
    if not shutil.which("dns-sd"):
        print("! dns-sd not found — the phone won't discover this automatically")
        return None
    return subprocess.Popen(
        ["dns-sd", "-R", SERVICE_NAME, SERVICE_TYPE, "local", str(port)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )


def serve(root: Path, port: int = DEFAULT_PORT) -> None:
    token = read_or_create_token(root)

    handler = type("BoundSyncHandler", (SyncHandler,), {"root": root, "token": token})
    httpd = ThreadingHTTPServer(("0.0.0.0", port), handler)

    bonjour = advertise(port)
    hostname = os.uname().nodename

    print(f"Sync server on http://{hostname}:{port}")
    print(f"  logs   -> {root / 'logs' / 'latest.json'}")
    print(f"  token  -> {token_path(root)}")
    print(f"  bonjour: {SERVICE_NAME}.{SERVICE_TYPE} {'(advertising)' if bonjour else '(off)'}")
    print("Ctrl-C to stop.\n")

    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    try:
        thread.join()
    except KeyboardInterrupt:
        print("\nStopping.")
    finally:
        httpd.shutdown()
        if bonjour:
            bonjour.terminate()
