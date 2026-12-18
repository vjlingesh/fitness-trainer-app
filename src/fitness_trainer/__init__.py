"""Data-driven personal fitness roadmap.

The YAML files in ``catalog/`` are the single source of truth. Models load and
validate them; the renderer turns them into human-readable markdown in ``plans/``.
A future iOS app can consume the same YAML/JSON schema.
"""

__version__ = "0.1.0"
