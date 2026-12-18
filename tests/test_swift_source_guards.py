"""Guards against source shapes we already know are bugs, checked as text.

Companion to the `calendar.py` string-absence checks in `test_export.py` — same
technique, aimed at the iOS side. See the "heatmap doesn't cool down" fix: a `let`
stored property initialised to `Date()` freezes at app launch, because a SwiftUI
`View` struct's stored properties are captured once, when the struct is built, and a
backgrounded tab can go days without being rebuilt. `TodayView` is the reference for
the correct shape — `@State private var today = Date()`, refreshed from
`.onChange(of: scenePhase)`.
"""

from __future__ import annotations

import re
from pathlib import Path

VIEWS_DIR = Path(__file__).resolve().parents[1] / "ios" / "FitnessTrainer" / "Views"

_LET_DATE_NOW = re.compile(
    r"^(?:(?:private|fileprivate|internal|public|static)\s+)*"
    r"let\s+\w+(?:\s*:\s*\w+)?\s*=\s*Date\(\)\s*$"
)
_TYPE_OPENER = re.compile(r"\b(?:struct|class|enum|extension|protocol)\b[^{}]*$")


def _stored_date_now_lets(source: str) -> list[str]:
    """Lines with a `let` stored property literally initialised to `Date()`.

    Tracks brace depth to tell a stored property (declared directly inside a
    struct/class/enum/extension body) from a `let` local to a function, computed
    property, or closure body one level deeper — the latter is re-evaluated on every
    call and can't go stale the way a stored one can.
    """
    hits: list[str] = []
    stack: list[str] = []  # 'type' or 'code' per open brace, innermost last
    for line in source.splitlines():
        stripped = line.strip()
        if stack and stack[-1] == "type" and _LET_DATE_NOW.match(stripped):
            hits.append(stripped)
        for i, ch in enumerate(line):
            if ch == "{":
                prefix = line[:i]
                stack.append("type" if _TYPE_OPENER.search(prefix) else "code")
            elif ch == "}" and stack:
                stack.pop()
    return hits


def test_no_view_freezes_a_date_in_a_stored_let():
    """A `let` stored property can't refresh; only `@State private var` can.

    Fails on the exact shape this bug was (`private let today = Date()` as a stored
    property). Must not fire on `@State private var today = Date()`, on a `let`
    local to a function or computed property body, or on a `var date: Date = Date()`
    parameter default — those aren't stored `let`s at all.
    """
    offenders: dict[str, list[str]] = {}
    for path in sorted(VIEWS_DIR.glob("*.swift")):
        hits = _stored_date_now_lets(path.read_text(encoding="utf-8"))
        if hits:
            offenders[path.name] = hits

    assert not offenders, (
        "a `let` stored property initialised to `Date()` freezes at whatever moment "
        "the view struct was built, and a backgrounded SwiftUI tab can go days "
        "without rebuilding — this is exactly the heatmap-staleness bug. Use "
        "`TodayView`'s pattern instead: `@State private var today = Date()` plus "
        "`@Environment(\\.scenePhase)` and `.onChange(of: scenePhase)` to refresh it "
        f"on return to foreground. Offending lines: {offenders}"
    )
