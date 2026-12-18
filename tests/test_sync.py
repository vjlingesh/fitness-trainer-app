"""The sync server, exercised over a real socket.

Storage is the part worth testing hard: it holds the only copy of months of training
data, and it is written by a phone that may be on a flaky wifi halfway through a POST.
"""

from __future__ import annotations

import json
import threading
import urllib.error
import urllib.request
from http.server import ThreadingHTTPServer
from pathlib import Path

import pytest

from fitness_trainer import sync


@pytest.fixture
def server(tmp_path: Path):
    """A live server on an ephemeral port, rooted in a temp repo."""
    token = sync.read_or_create_token(tmp_path)
    handler = type("Bound", (sync.SyncHandler,), {"root": tmp_path, "token": token})
    httpd = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    thread = threading.Thread(target=httpd.serve_forever, daemon=True)
    thread.start()
    port = httpd.server_address[1]
    yield f"http://127.0.0.1:{port}", token, tmp_path
    httpd.shutdown()


def post(url: str, body: bytes, token: str | None) -> tuple[int, dict]:
    request = urllib.request.Request(url, data=body, method="POST")
    if token:
        request.add_header("X-Sync-Token", token)
    try:
        with urllib.request.urlopen(request) as response:
            return response.status, json.loads(response.read())
    except urllib.error.HTTPError as exc:
        return exc.code, json.loads(exc.read())


def get(url: str, token: str | None) -> tuple[int, bytes]:
    request = urllib.request.Request(url)
    if token:
        request.add_header("X-Sync-Token", token)
    try:
        with urllib.request.urlopen(request) as response:
            return response.status, response.read()
    except urllib.error.HTTPError as exc:
        return exc.code, exc.read()


EXPORT = json.dumps(
    {
        "exportedAt": "2026-07-30T09:00:00Z",
        "planGenerated": "2026-07-30",
        "sessions": [{"id": "a", "title": "Lower A", "done": True}],
        "supplementTicks": [{"id": "creatine", "day": "2026-07-30"}],
        "mealTicks": [],
        "sleep": [{"day": "2026-07-30", "hours": 7.5}],
    }
).encode()


def test_an_upload_lands_in_logs(server):
    url, token, root = server
    status, body = post(f"{url}/logs", EXPORT, token)

    assert status == 200
    assert body["sessions"] == 1
    stored = json.loads((root / "logs" / "latest.json").read_text())
    assert stored["sessions"][0]["title"] == "Lower A"


def test_a_second_upload_overwrites_rather_than_accumulating(server):
    """One file, not a folder of dated snapshots — a full dump kept per-day grows
    quadratically for no benefit git doesn't already provide."""
    url, token, root = server
    post(f"{url}/logs", EXPORT, token)
    later = json.loads(EXPORT)
    later["sessions"].append({"id": "b", "title": "Upper", "done": True})
    post(f"{url}/logs", json.dumps(later).encode(), token)

    files = sorted(p.name for p in (root / "logs").iterdir() if p.suffix != ".txt")
    assert files == ["latest.json", "latest.json.previous"]
    assert len(json.loads((root / "logs" / "latest.json").read_text())["sessions"]) == 2


def test_the_previous_copy_is_kept_one_generation(server):
    url, token, root = server
    post(f"{url}/logs", EXPORT, token)
    second = json.loads(EXPORT)
    second["sessions"] = []
    post(f"{url}/logs", json.dumps(second).encode(), token)

    previous = json.loads((root / "logs" / "latest.json.previous").read_text())
    assert len(previous["sessions"]) == 1, "the copy before the overwrite survives"


def test_a_request_without_the_token_is_refused(server):
    url, _, root = server
    status, body = post(f"{url}/logs", EXPORT, None)

    assert status == 401
    assert "token" in body["error"].lower()
    assert not (root / "logs" / "latest.json").exists(), "nothing written"


def test_a_wrong_token_is_refused(server):
    url, _, root = server
    status, _ = post(f"{url}/logs", EXPORT, "not-the-token")
    assert status == 401
    assert not (root / "logs" / "latest.json").exists()


def test_junk_is_rejected_without_touching_the_stored_logs(server):
    """A truncated or corrupt upload must not destroy what's already there."""
    url, token, root = server
    post(f"{url}/logs", EXPORT, token)

    status, body = post(f"{url}/logs", b"{ this is not json", token)
    assert status == 400
    assert "not JSON" in body["error"]

    survived = json.loads((root / "logs" / "latest.json").read_text())
    assert len(survived["sessions"]) == 1


def test_valid_json_that_is_not_an_export_is_rejected(server):
    url, token, root = server
    status, body = post(f"{url}/logs", b'{"hello": "world"}', token)
    assert status == 400
    assert "sessions" in body["error"]
    assert not (root / "logs" / "latest.json").exists()


def test_the_plan_is_served_back(server):
    """So catalog edits can reach the phone without an Xcode rebuild."""
    url, token, root = server
    plan = root / "ios" / "FitnessTrainer" / "Resources" / "plan.json"
    plan.parent.mkdir(parents=True, exist_ok=True)
    plan.write_text('{"schemaVersion": 2}')

    status, body = get(f"{url}/plan.json", token)
    assert status == 200
    assert json.loads(body)["schemaVersion"] == 2


def test_the_plan_route_needs_the_token_too(server):
    url, _, _ = server
    status, _ = get(f"{url}/plan.json", None)
    assert status == 401


def test_health_needs_no_token_so_the_phone_can_probe(server):
    url, _, _ = server
    status, body = get(f"{url}/health", None)
    assert status == 200
    assert json.loads(body)["ok"] is True


def test_the_token_is_stable_across_restarts(tmp_path: Path):
    first = sync.read_or_create_token(tmp_path)
    assert sync.read_or_create_token(tmp_path) == first, "regenerating would break the phone"
    assert sync.token_path(tmp_path).stat().st_mode & 0o777 == 0o600
