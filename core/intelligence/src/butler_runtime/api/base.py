"""Shared Pydantic base: camelCase on the wire, immutable, unknown fields rejected."""

from __future__ import annotations

from typing import Any

from pydantic import BaseModel, ConfigDict
from pydantic.alias_generators import to_camel


class WireModel(BaseModel):
    model_config = ConfigDict(
        alias_generator=to_camel,
        populate_by_name=True,
        frozen=True,
        extra="forbid",
    )

    def to_wire(self) -> dict[str, Any]:
        """Serialise with wire (camelCase) names, dropping unset optional fields."""
        return self.model_dump(by_alias=True, exclude_none=True, mode="json")
