# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors
"""Isolate long-lived JS memory from the app, bridge, browser and model."""

import argparse
import json
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import time


def exercise(binary, meter, calls):
    # The standard runner protocol uses fd 3. Only evaluate arithmetic, with
    # one value set once in the session and one changing in each snippet.
    parent, child = socket.socketpair()
    parent.settimeout(10)
    pid = os.posix_spawn(
        str(binary),
        [str(binary)],
        os.environ,
        file_actions=[(os.POSIX_SPAWN_DUP2, child.fileno(), 3)],
    )
    child.close()
    try:
        with parent, parent.makefile("rb") as reader:
            start = time.monotonic()
            for i in range(calls + 1):
                code = (
                    "var seed=3"
                    if i == 0
                    else f"JSON.stringify([seed,{i}].map(x=>x+10))"
                )
                parent.sendall(
                    json.dumps({"evaluate": {"code": code}}).encode() + b"\n"
                )
                ending = json.loads(reader.readline())["finished"]["ending"]
                if i and ending["value"] != f"[13,{i + 10}]":
                    raise RuntimeError(f"Session value changed after {i} calls")
                if i % max(1, calls // 10) == 0 or i == calls:
                    sample = subprocess.check_output(
                        [meter, "--pid", str(pid)], text=True
                    )
                    print(
                        i,
                        round(time.monotonic() - start, 3),
                        round(float(sample), 2),
                        flush=True,
                    )
    finally:
        parent.close()
        _, status = os.waitpid(pid, 0)
    if status:
        raise RuntimeError(f"Worker exited with status {status}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--calls", type=int, default=100_000)
    args = parser.parse_args()
    if args.calls <= 0:
        parser.error("Specify a positive number of calls")
    with tempfile.TemporaryDirectory() as folder:
        meter = Path(folder) / "footprint"
        subprocess.run(
            ["swiftc", Path(__file__).with_name("footprint.swift"), "-o", meter],
            check=True,
        )
        print("calls seconds physical_MiB")
        exercise(args.binary.resolve(), meter, args.calls)
