"""Typed runtime errors (shared/schemas/runtime/RuntimeError.schema.json)."""

from __future__ import annotations

from enum import StrEnum

from pydantic import Field

from butler_runtime.api.base import WireModel


class ErrorCode(StrEnum):
    INVALID_REQUEST = "invalid_request"
    UNSUPPORTED_VERSION = "unsupported_version"
    PROVIDER_AUTH = "provider_auth"
    PROVIDER_RATE_LIMITED = "provider_rate_limited"
    PROVIDER_UNAVAILABLE = "provider_unavailable"
    TIMEOUT = "timeout"
    CANCELLED = "cancelled"
    SCHEMA_VIOLATION = "schema_violation"
    POLICY_DENIED = "policy_denied"
    INTERNAL = "internal"


RETRYABLE_CODES = frozenset({ErrorCode.PROVIDER_RATE_LIMITED, ErrorCode.PROVIDER_UNAVAILABLE})

# Plain-language defaults. They never include prompts, completions, or secrets.
DEFAULT_MESSAGES: dict[ErrorCode, str] = {
    ErrorCode.INVALID_REQUEST: "The request was not valid.",
    ErrorCode.UNSUPPORTED_VERSION: "Butler and its assistant runtime need matching versions.",
    ErrorCode.PROVIDER_AUTH: "The model provider rejected the saved key.",
    ErrorCode.PROVIDER_RATE_LIMITED: "The model provider is busy. Try again shortly.",
    ErrorCode.PROVIDER_UNAVAILABLE: "The model provider is unavailable right now.",
    ErrorCode.TIMEOUT: "The request took too long.",
    ErrorCode.CANCELLED: "The request was cancelled.",
    ErrorCode.SCHEMA_VIOLATION: "The model's answer did not match the expected shape.",
    ErrorCode.POLICY_DENIED: "Butler's settings don't allow this request.",
    ErrorCode.INTERNAL: "Something went wrong in the assistant runtime.",
}


class RuntimeErrorModel(WireModel):
    code: ErrorCode
    message: str = Field(min_length=1, max_length=500)
    retryable: bool
    retry_after_ms: int | None = Field(default=None, ge=0, le=3_600_000)


class RuntimeFault(Exception):
    """Raised anywhere in the runtime; converted to a RuntimeError frame at the boundary."""

    def __init__(self, code: ErrorCode, message: str | None = None, retry_after_ms: int | None = None) -> None:
        self.code = code
        self.message = (message or DEFAULT_MESSAGES[code])[:500]
        self.retry_after_ms = retry_after_ms
        super().__init__(f"{code.value}: {self.message}")

    @property
    def retryable(self) -> bool:
        return self.code in RETRYABLE_CODES

    def to_model(self) -> RuntimeErrorModel:
        return RuntimeErrorModel(
            code=self.code,
            message=self.message,
            retryable=self.retryable,
            retry_after_ms=self.retry_after_ms,
        )
