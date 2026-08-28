# Path: apps/cli/src/ytak_cli/bridge.py
# Brief: Serve the versioned local JSON bridge over standard streams.

"""Line-oriented local bridge transport for native adapters."""

from __future__ import annotations

import sys
from typing import TextIO
from uuid import UUID

from yt_archive_core.protocol import BridgeError, BridgeResponse, decode_request, encode_response

_NULL_REQUEST_ID = UUID(int=0)


def serve(input_stream: TextIO, output_stream: TextIO) -> None:
    """Read bridge requests and write exactly one response per input line.

    Args:
        input_stream: Text stream containing one JSON request per line.
        output_stream: Text stream receiving one JSON response per line.
    """
    for line in input_stream:
        if not line.strip():
            continue
        try:
            request = decode_request(line)
            response = BridgeResponse(
                request_id=request.request_id,
                ok=False,
                error=BridgeError(code="not_implemented", message=f"Operation '{request.operation}' is not implemented"),
            )
        except ValueError:
            response = BridgeResponse(
                request_id=_NULL_REQUEST_ID,
                ok=False,
                error=BridgeError(code="invalid_request", message="Request is not valid bridge JSON"),
            )
        output_stream.write(encode_response(response) + "\n")
        output_stream.flush()


def main() -> int:
    """Run the bridge using standard input and output."""
    serve(sys.stdin, sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main())
