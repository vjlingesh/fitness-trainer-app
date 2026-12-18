"""The 3D body map's web shell must be self-contained, and must not compute colour.

The shell renders `body.glb` in a WebView. Two properties are worth asserting here rather than
discovering on a phone: it fetches nothing over the network (the spec requires the map to work
offline with the model in the app bundle), and it does not reimplement the heat ramp.

Native owns the ramp — `Theme.heat` in Swift, `heat(t, dark)` in Kotlin, both tuned by eye and
pinned by `DesignSystemTests` / `HeatRampTest`. A third implementation in JavaScript would be
pinned by nothing, which is exactly the drift both `CLAUDE.md`s warn about.
"""

from __future__ import annotations

import re
from pathlib import Path

WEB = Path(__file__).parent.parent / "src" / "fitness_trainer" / "bodymesh" / "web"


def test_shell_exists():
    assert (WEB / "body.html").is_file()


def test_shell_loads_nothing_from_the_network():
    html = (WEB / "body.html").read_text()
    for pattern in ("http://", "https://cdn", "unpkg", "jsdelivr"):
        assert pattern not in html, f"web shell references {pattern!r} — it must work offline"


def test_shell_does_not_compute_heat_colours():
    """A colour computed here is a third copy of the ramp that no test pins."""
    html = (WEB / "body.html").read_text()
    for banned in ("hsl(", "lerp(", "heatColor", "0.8 * debt"):
        assert banned not in html, f"web shell looks like it computes colour: {banned!r}"


def test_every_referenced_local_script_exists():
    html = (WEB / "body.html").read_text()
    referenced = re.findall(r'"(\./[^"]+\.js)"', html)
    assert referenced, "expected the shell to reference its bundled three.js"
    for src in referenced:
        assert (WEB / src).is_file(), f"missing {src}"


def test_three_js_is_bundled():
    assert (WEB / "three" / "build" / "three.module.min.js").is_file()
    assert (WEB / "three" / "examples" / "jsm" / "loaders" / "GLTFLoader.js").is_file()
    assert (WEB / "three" / "examples" / "jsm" / "controls" / "OrbitControls.js").is_file()
