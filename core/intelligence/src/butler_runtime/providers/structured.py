"""Structured-output validation: unvalidated JSON never leaves the runtime."""

from __future__ import annotations

import json
from typing import Any

from jsonschema import Draft202012Validator
from jsonschema.exceptions import SchemaError

from butler_runtime.api.errors import ErrorCode, RuntimeFault


def check_schema(schema: dict[str, Any]) -> None:
    try:
        Draft202012Validator.check_schema(schema)
    except SchemaError as exc:
        raise RuntimeFault(ErrorCode.INVALID_REQUEST, "responseSchema is not a valid JSON Schema.") from exc


def validate_structured(text: str | None, schema: dict[str, Any]) -> dict[str, Any]:
    """Parse model text as JSON and validate it. Raises schema_violation on any failure."""
    if not text:
        raise RuntimeFault(ErrorCode.SCHEMA_VIOLATION)
    try:
        value = json.loads(text)
    except json.JSONDecodeError as exc:
        raise RuntimeFault(ErrorCode.SCHEMA_VIOLATION) from exc
    if not isinstance(value, dict):
        raise RuntimeFault(ErrorCode.SCHEMA_VIOLATION)
    if next(Draft202012Validator(schema).iter_errors(value), None) is not None:
        raise RuntimeFault(ErrorCode.SCHEMA_VIOLATION)
    return value
