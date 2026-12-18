"""Assemble the generated markdown into one self-contained HTML page.

Reads the files ``render.write_all`` produced, converts each to HTML, and wraps
them in a single page with a sidebar nav and embedded CSS (no external assets, so
it works offline by double-clicking). Light/dark aware.
"""

from __future__ import annotations

import re
from pathlib import Path

import markdown

# section id -> (title, source file relative to repo root)
SECTIONS: list[tuple[str, str, str]] = [
    ("roadmap", "Roadmap", "docs/roadmap.md"),
    ("phase0", "Weekly · This Month", "plans/10-week-phase0-july.md"),
    ("phase1", "Weekly · Gym Phase", "plans/11-week-phase1-gym.md"),
    ("monthly", "Monthly Planner", "plans/05-monthly-planner.md"),
    ("nutrition", "Nutrition", "plans/30-nutrition.md"),
    ("supplements", "Supplements", "plans/20-supplements.md"),
    ("recovery", "Recovery", "plans/40-recovery.md"),
    ("exercises", "Exercises", "plans/50-exercise-library.md"),
]

# map a source basename to its in-page anchor so cross-links stay internal
_BASENAME_TO_ANCHOR = {Path(src).name: f"#{sid}" for sid, _, src in SECTIONS}
_BASENAME_TO_ANCHOR["roadmap.md"] = "#roadmap"

CSS = """
:root {
  --bg: #f7f7f4; --panel: #fff; --text: #1c1c1a; --muted: #6b6b63;
  --accent: #4a7c59; --accent-soft: #e7efe8; --border: #e2e2dc; --code: #f0f0ea;
}
@media (prefers-color-scheme: dark) {
  :root {
    --bg: #17181a; --panel: #1f2124; --text: #e7e7e2; --muted: #9a9a92;
    --accent: #86c99a; --accent-soft: #24302a; --border: #2e3033; --code: #26282b;
  }
}
* { box-sizing: border-box; }
body {
  margin: 0; background: var(--bg); color: var(--text);
  font: 16px/1.6 -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
  display: flex;
}
a { color: var(--accent); text-decoration: none; }
a:hover { text-decoration: underline; }
nav {
  position: sticky; top: 0; align-self: flex-start; height: 100vh;
  min-width: 210px; padding: 28px 18px; background: var(--panel);
  border-right: 1px solid var(--border); overflow-y: auto;
}
nav h1 { font-size: 15px; letter-spacing: .04em; text-transform: uppercase; color: var(--muted); margin: 0 0 14px; }
nav a { display: block; padding: 8px 12px; border-radius: 8px; color: var(--text); font-weight: 500; }
nav a:hover { background: var(--accent-soft); text-decoration: none; }
main { flex: 1; max-width: 860px; margin: 0 auto; padding: 40px 32px 120px; }
section { scroll-margin-top: 20px; padding-bottom: 40px; border-bottom: 1px solid var(--border); margin-bottom: 40px; }
section:last-child { border-bottom: none; }
h1, h2, h3 { line-height: 1.25; }
h1 { font-size: 30px; margin-top: 0; }
h2 { font-size: 22px; margin-top: 34px; border-bottom: 1px solid var(--border); padding-bottom: 6px; }
h3 { font-size: 17px; margin-top: 24px; color: var(--accent); }
table { border-collapse: collapse; width: 100%; margin: 16px 0; font-size: 14px; display: block; overflow-x: auto; }
th, td { border: 1px solid var(--border); padding: 8px 10px; text-align: left; vertical-align: top; }
th { background: var(--accent-soft); }
code { background: var(--code); padding: 2px 6px; border-radius: 5px; font-size: 13px; }
pre { background: var(--code); padding: 14px 16px; border-radius: 10px; overflow-x: auto; }
pre code { background: none; padding: 0; }
blockquote {
  margin: 16px 0; padding: 10px 16px; border-left: 3px solid var(--accent);
  background: var(--accent-soft); border-radius: 0 8px 8px 0; color: var(--muted);
}
ul { padding-left: 22px; }
li { margin: 3px 0; }
@media (max-width: 720px) {
  body { flex-direction: column; }
  nav { position: static; height: auto; min-width: 0; width: 100%; display: flex; flex-wrap: wrap; gap: 4px; }
  nav h1 { width: 100%; }
  main { padding: 24px 18px 80px; }
}

/* Weekly calendar grid */
.cal-wrap { overflow-x: auto; margin: 20px 0; -webkit-overflow-scrolling: touch; }
table.cal { display: table; width: 100%; min-width: 720px; font-size: 12.5px; table-layout: fixed; }
table.cal th, table.cal td { border: 1px solid var(--border); padding: 7px 8px; vertical-align: top; }
table.cal thead th { background: var(--accent); color: #fff; text-align: center; position: sticky; top: 0; }
@media (prefers-color-scheme: dark) { table.cal thead th { color: #10120f; } }
table.cal th.rowhead { background: var(--accent-soft); text-align: left; white-space: nowrap; font-size: 12px; width: 74px; }
table.cal td { line-height: 1.55; }
.cal-note { font-size: 12.5px; color: var(--muted); }
"""

PAGE = """<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Fitness Roadmap</title>
<style>{css}</style>
</head>
<body>
<nav>
<h1>Fitness Roadmap</h1>
{navlinks}
</nav>
<main>
{sections}
</main>
</body>
</html>
"""


def _rewrite_links(html: str) -> str:
    """Turn cross-file .md links into in-page anchors."""

    def repl(match: re.Match) -> str:
        href = match.group(1)
        base = href.split("/")[-1]
        if base in _BASENAME_TO_ANCHOR:
            return f'href="{_BASENAME_TO_ANCHOR[base]}"'
        return match.group(0)

    return re.sub(r'href="([^"]+\.md)"', repl, html)


def build_site(root: Path) -> Path:
    md = markdown.Markdown(extensions=["tables", "fenced_code", "sane_lists"])
    nav_links: list[str] = []
    section_html: list[str] = []
    for sid, title, src in SECTIONS:
        path = root / src
        if not path.exists():
            continue
        md.reset()
        body = _rewrite_links(md.convert(path.read_text(encoding="utf-8")))
        nav_links.append(f'<a href="#{sid}">{title}</a>')
        section_html.append(f'<section id="{sid}">\n{body}\n</section>')

    page = PAGE.format(css=CSS, navlinks="\n".join(nav_links), sections="\n".join(section_html))
    out_dir = root / "site"
    out_dir.mkdir(exist_ok=True)
    out = out_dir / "index.html"
    out.write_text(page, encoding="utf-8")
    return out
