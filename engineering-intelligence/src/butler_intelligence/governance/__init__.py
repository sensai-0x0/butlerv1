"""Governance: who may change memory, how, and with what provenance."""


class GovernanceError(ValueError):
    """Raised when an operation would violate memory governance policy."""
