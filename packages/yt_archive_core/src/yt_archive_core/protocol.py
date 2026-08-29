# Path: packages/yt_archive_core/src/yt_archive_core/protocol.py
# Brief: Define the versioned local JSON bridge envelope.

"""Pydantic models for local adapter-to-core messages."""

from __future__ import annotations

import json
from typing import Any, Literal
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, model_validator

PROTOCOL_VERSION = 1
BridgeOperation = Literal["inspect", "preview", "preflight", "archive", "cancel"]


class BridgeError(BaseModel):
    """Describe one machine-readable bridge error."""

    model_config = ConfigDict(extra="forbid")

    code: str = Field(min_length=1)
    message: str = Field(min_length=1)


class BridgeRequest(BaseModel):
    """Represent one request sent over the local JSON bridge."""

    model_config = ConfigDict(extra="forbid")

    protocol_version: Literal[1] = PROTOCOL_VERSION
    request_id: UUID
    operation: BridgeOperation
    payload: dict[str, Any] = Field(default_factory=dict)


class BridgeResponse(BaseModel):
    """Represent one response returned over the local JSON bridge."""

    model_config = ConfigDict(extra="forbid")

    protocol_version: Literal[1] = PROTOCOL_VERSION
    request_id: UUID
    ok: bool
    payload: dict[str, Any] = Field(default_factory=dict)
    error: BridgeError | None = None

    @model_validator(mode="after")
    def validate_outcome(self) -> BridgeResponse:
        """Reject responses whose success flag conflicts with their payload."""
        if self.ok and self.error is not None:
            raise ValueError("successful response must not contain an error")
        if not self.ok and self.error is None:
            raise ValueError("failed response requires an error")
        return self


def decode_request(raw: str) -> BridgeRequest:
    """Decode one JSON line into a validated bridge request.

    Args:
        raw: JSON request text without a required trailing newline.

    Returns:
        The validated request.

    Raises:
        ValueError: If the input is malformed or violates the protocol schema.
    """
    try:
        return BridgeRequest.model_validate_json(raw)
    except (TypeError, ValueError) as error:
        raise ValueError("invalid bridge request") from error


def encode_response(response: BridgeResponse) -> str:
    """Encode one validated response as a single JSON line."""
    return json.dumps(response.model_dump(mode="json"), separators=(",", ":"))