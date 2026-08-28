# Path: tests/test_protocol.py
# Brief: Verify the versioned local JSON bridge contract.

from uuid import uuid4

import pytest
from pydantic import ValidationError
from yt_archive_core.protocol import BridgeError, BridgeRequest, BridgeResponse, decode_request, encode_response


def test_bridge_request_round_trips_as_versioned_json():
    """A valid request preserves operation, identity, and payload."""
    request_id = uuid4()
    request = decode_request(
        BridgeRequest(request_id=request_id, operation="inspect", payload={"url": "https://example.com"}).model_dump_json()
    )

    assert request.protocol_version == 1
    assert request.request_id == request_id
    assert request.payload["url"] == "https://example.com"


def test_bridge_request_rejects_unknown_operation():
    """Unsupported operations fail validation instead of being ignored."""
    with pytest.raises(ValueError, match="invalid bridge request"):
        decode_request('{"request_id":"00000000-0000-0000-0000-000000000001","operation":"unknown"}')


def test_bridge_response_requires_error_for_failure():
    """A failed response cannot omit its machine-readable error."""
    with pytest.raises(ValidationError, match="failed response requires an error"):
        BridgeResponse(request_id=uuid4(), ok=False)


def test_bridge_response_is_one_json_line():
    """Response encoding is compact and keeps the request identity."""
    response = BridgeResponse(request_id=uuid4(), ok=False, error=BridgeError(code="invalid_request", message="Bad input"))

    encoded = encode_response(response)

    assert "\n" not in encoded
    assert '"ok":false' in encoded
    assert '"code":"invalid_request"' in encoded