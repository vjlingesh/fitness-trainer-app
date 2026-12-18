"""Circuits: a grouping over a slot's own movements, and the rules that keep it one.

A clinician may prescribe work in circuits, where which movements run back to back is part of
the prescription. The example catalog authors one circuit, but the rules are checked against
hand-built slots so the validator is exercised whatever a catalog contains.
"""

from __future__ import annotations

import pytest

from fitness_trainer.loader import _check_circuits
from fitness_trainer.models import Circuit, Exercise, SessionSlot


def _exercises(*ids: str) -> dict[str, Exercise]:
    return {
        ex_id: Exercise(
            id=ex_id,
            name=ex_id,
            muscles=["quads"],
            pattern="squat",
            gym="Do it.",
            home="Do it at home.",
        )
        for ex_id in ids
    }


def _slot(detail: str, circuits: list[Circuit]) -> SessionSlot:
    return SessionSlot(
        kind="strength",
        time_of_day="AM",
        title="Lower A",
        detail=detail,
        circuits=circuits,
    )


def test_a_circuit_may_only_name_movements_the_slot_already_has():
    """The failure this prevents is a movement on the phone that credits nothing.

    `detail` is what `exercise_ids` reads, what the muscles are derived from and what the
    adaptive engine rebuilds. An id that reaches a screen through a circuit alone would render,
    fail to log and pay down no deficit — all silently.
    """
    slot = _slot("rdl, plank", [Circuit(name="Circuit 1", exercises=["rdl", "bent_over_row"])])
    with pytest.raises(ValueError, match="not in this slot's detail"):
        _check_circuits(slot, _exercises("rdl", "plank", "bent_over_row"), "where")


def test_a_movement_runs_in_one_circuit():
    slot = _slot(
        "rdl, plank",
        [
            Circuit(name="Circuit 1", exercises=["rdl"]),
            Circuit(name="Circuit 2", exercises=["rdl", "plank"]),
        ],
    )
    with pytest.raises(ValueError, match="more than one circuit"):
        _check_circuits(slot, _exercises("rdl", "plank"), "where")


def test_an_empty_circuit_is_refused():
    slot = _slot("rdl", [Circuit(name="Circuit 1", exercises=[])])
    with pytest.raises(ValueError, match="names no exercises"):
        _check_circuits(slot, _exercises("rdl"), "where")


def test_a_movement_in_no_circuit_is_fine():
    """Partial grouping is legal: circuits describe how *some* of a session runs."""
    slot = _slot("rdl, plank", [Circuit(name="Circuit 1", exercises=["rdl"])])
    _check_circuits(slot, _exercises("rdl", "plank"), "where")
