"""Shared helper utilities for Agora desk modules."""

from typing import Any, Dict


def reject(reason: str, detail: str) -> Dict[str, Any]:
    """Return a standard v1 desk rejection envelope."""
    return {'v': 1, 'kind': 'reject', 'payload': {'reason': reason, 'detail': detail}}
