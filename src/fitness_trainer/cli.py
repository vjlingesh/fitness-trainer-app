"""Command-line entry point.

plan render                 # regenerate all markdown in plans/ and docs/roadmap.md
plan export                 # write plan.json for the iOS app
plan show week [--phase X]  # print a weekly plan to stdout
plan show supplements|nutrition|recovery|exercises|roadmap
"""

from __future__ import annotations

import argparse
from pathlib import Path

from . import render
from .loader import load_roadmap


def _repo_root() -> Path:
    # src/fitness_trainer/cli.py -> repo root is three parents up
    return Path(__file__).resolve().parents[2]


def cmd_render(args: argparse.Namespace) -> int:
    root = _repo_root()
    written = render.write_all(root)
    print(f"Rendered {len(written)} files:")
    for p in written:
        print(f"  {p.relative_to(root)}")
    return 0


def cmd_site(args: argparse.Namespace) -> int:
    root = _repo_root()
    render.write_all(root)  # ensure markdown is fresh first
    from . import site

    out = site.build_site(root)
    print(f"Built {out.relative_to(root)}")
    return 0


def cmd_export(args: argparse.Namespace) -> int:
    root = _repo_root()
    from . import export
    from .loader import set_catalog

    if args.catalog:
        set_catalog(Path(args.catalog))
    out = export.write_plan(root, target=args.target, out=Path(args.out) if args.out else None)
    try:
        print(f"Wrote {out.relative_to(root)}")
    except ValueError:  # an --out outside the repo
        print(f"Wrote {out}")
    return 0


def cmd_serve(args: argparse.Namespace) -> int:
    root = _repo_root()
    from . import sync

    sync.serve(root, port=args.port)
    return 0


def cmd_show(args: argparse.Namespace) -> int:
    data = load_roadmap()
    section = args.section
    if section == "week":
        phase = next((p for p in data.phases if args.phase in p.id), data.phases[0])
        print(render.render_week(phase, data))
    elif section == "supplements":
        print(render.render_supplements(data))
    elif section == "nutrition":
        print(render.render_nutrition(data))
    elif section == "monthly":
        print(render.render_monthly(data))
    elif section == "recovery":
        print(render.render_recovery(data))
    elif section == "exercises":
        print(render.render_exercise_library(data))
    elif section == "roadmap":
        print(render.render_roadmap(data))
    else:  # pragma: no cover - argparse restricts choices
        print(f"unknown section: {section}")
        return 1
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(prog="plan", description="Personal fitness roadmap generator.")
    sub = parser.add_subparsers(dest="command", required=True)

    p_render = sub.add_parser("render", help="Regenerate all markdown plans.")
    p_render.set_defaults(func=cmd_render)

    p_site = sub.add_parser("site", help="Render markdown, then build the HTML page in site/.")
    p_site.set_defaults(func=cmd_site)

    p_export = sub.add_parser("export", help="Write plan.json for one of the apps.")
    p_export.add_argument(
        "--target",
        choices=sorted(("ios", "android")),
        default="ios",
        help="Which app's bundle to write into (default: ios).",
    )
    p_export.add_argument("--catalog", help="Catalog directory to read instead of the bundled one.")
    p_export.add_argument("--out", help="Explicit output path, overriding --target.")
    p_export.set_defaults(func=cmd_export)

    p_serve = sub.add_parser(
        "serve", help="Run the LAN sync server so the phone can post its logs here."
    )
    p_serve.add_argument("--port", type=int, default=8787)
    p_serve.set_defaults(func=cmd_serve)

    p_show = sub.add_parser("show", help="Print a section to stdout.")
    p_show.add_argument(
        "section",
        choices=["week", "monthly", "supplements", "nutrition", "recovery", "exercises", "roadmap"],
    )
    p_show.add_argument(
        "--phase", default="phase0", help="Substring of phase id (default: phase0)."
    )
    p_show.set_defaults(func=cmd_show)

    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())
