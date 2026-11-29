#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

"""Measure warm message latency through a built computer CLI. No app access is needed."""

import argparse
import json
import statistics
import subprocess
import time


def benchmark(executable):
    with subprocess.Popen([executable, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as server:
        for size in (32, 65536, 524288, 2097152):
            request = {"jsonrpc": "2.0", "id": 1, "method": "ping", "padding": "a" * size}
            message = json.dumps(request).encode() + b"\n"
            samples = []
            for _ in range(10):
                start = time.monotonic_ns()
                server.stdin.write(message)
                server.stdin.flush()
                reply = server.stdout.readline()
                elapsed = (time.monotonic_ns() - start) / 1_000_000
                if json.loads(reply) != {"jsonrpc": "2.0", "id": 1, "result": {}}:
                    raise RuntimeError("Unexpected ping reply")
                samples.append(elapsed)
            print(f"{size:>8} padding bytes   {statistics.median(samples[1:]):8.3f} ms median")
        server.stdin.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("computer", help="path to the computer executable")
    benchmark(parser.parse_args().computer)
