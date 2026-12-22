#!/usr/bin/env python3
"""Run JavaScript in the packaged host using the matching upstream gRPC schema."""

import importlib
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile

import grpc


TIMEOUT = 30
SERVICE = "/codex.code_mode.v1.CodeModeHost/"


def load_protocol(proto):
    with tempfile.TemporaryDirectory() as generated:
        subprocess.run(
            [os.getenv("PROTOC", "protoc"), f"--python_out={generated}", proto.name],
            cwd=proto.parent,
            check=True,
        )
        sys.path.insert(0, generated)
        try:
            return importlib.import_module("codex.code_mode.v1_pb2")
        finally:
            sys.path.pop(0)


def exercise(channel, pb):
    def stream(method, request, response):
        call = channel.unary_stream(
            SERVICE + method, response_deserializer=response.FromString
        )
        return call(request.SerializeToString(), timeout=TIMEOUT)

    lease = stream("OpenSession", pb.OpenSessionRequest(), pb.SessionEvent)
    session_id = next(lease).opened.session_id
    if not session_id:
        raise RuntimeError("Code Mode host did not open a session")
    try:
        request = pb.ExecuteRequest(
            session_id=session_id,
            execution_id="release-smoke",
            tool_call_id="release-smoke-call",
            source='text("loong-" + (6 * 7))',
            yield_time_ms=15000,
        )
        events = list(stream("Execute", request, pb.ExecuteEvent))
        if not events or not events[-1].HasField("outcome"):
            raise RuntimeError(f"missing JavaScript result: {events}")
        result = events[-1].outcome
        if not result.HasField("completed") or result.completed.error_text:
            raise RuntimeError(f"JavaScript execution did not complete: {result}")
        if [item.text.text for item in result.content_items] != ["loong-42"]:
            raise RuntimeError(f"unexpected JavaScript result: {result}")
    finally:
        close = channel.unary_unary(SERVICE + "CloseSession")
        close(pb.CloseSessionRequest(session_id=session_id).SerializeToString(),
              timeout=TIMEOUT)
        lease.cancel()


def main(binary, proto):
    pb = load_protocol(Path(proto))
    with subprocess.Popen(
        [binary, "--listen", "grpc://127.0.0.1:0"], stdout=subprocess.PIPE, text=True
    ) as host:
        try:
            if not select.select([host.stdout], [], [], TIMEOUT)[0]:
                raise TimeoutError("Code Mode host did not announce its address")
            url = host.stdout.readline().strip()
            if not url.startswith("http://127.0.0.1:"):
                raise RuntimeError(f"unexpected Code Mode address: {url!r}")
            with grpc.insecure_channel(
                url.removeprefix("http://"), options=[("grpc.enable_http_proxy", 0)]
            ) as channel:
                exercise(channel, pb)
        finally:
            host.kill()
    print("Code Mode gRPC and JavaScript smoke test passed")


if __name__ == "__main__":
    main(*sys.argv[1:])
