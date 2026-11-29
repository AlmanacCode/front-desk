# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

"""Worker for click-latency. The launcher owns the fixture, session, and cleanup."""

import json
import os
import re
from pathlib import Path
import statistics
import subprocess
import sys
import time


def benchmark(server, app, directory):
    request_id = 0

    def request(method, params):
        nonlocal request_id
        request_id += 1
        message = dict(jsonrpc="2.0", id=request_id, method=method, params=params)
        server.stdin.write(json.dumps(message) + "\n")
        server.stdin.flush()
        reply = json.loads(server.stdout.readline())
        if reply.get("id") != request_id or "error" in reply:
            raise RuntimeError(reply)
        return reply["result"]

    def js(code):
        reply = request("tools/call", dict(name="js", arguments=dict(code=code, timeout_ms=5000)))
        if reply.get("isError"):
            raise RuntimeError(reply)
        return "\n".join(part.get("text", "") for part in reply["content"])

    request("initialize", dict(protocolVersion="2025-06-18"))
    js(f'const app=computer.app({json.dumps(app)},{{emit:false}})')
    # A large AppKit fixture can publish its ready file before macOS lists its windows.
    ready_by = time.monotonic() + 5
    while True:
        try:
            js('app.window("Alpha")')
            break
        except RuntimeError as error:
            reply = error.args[0]
            missing = isinstance(reply, dict) and any(
                part.get("text", "").startswith("[window_not_found]")
                for part in reply.get("content", [])
            )
            if not missing or time.monotonic() >= ready_by:
                raise
            time.sleep(0.1)
    js('const id=app.find("Stamp Alpha")[0].id')
    x, y = map(float, (directory / "button-center").read_text().split())
    js("const shot=app.screenshot({emit:false});"
       f"const pt=[Math.round(shot.width*{x}),Math.round(shot.height*{y})]")
    pid = int((directory / "pid").read_text())
    samples = []
    for i, target in enumerate(["id", "pt", "pt", "id"] * 7, 1):
        start = time.monotonic_ns()
        output = js(f"app.click({target})")
        end = time.monotonic_ns()
        count, received, front = map(int, (directory / "Alpha.receipt").read_text().split())
        if count != i or (directory / "Beta.receipt").exists() or not start <= received <= end:
            raise RuntimeError(f"Click {i} did not reach Alpha exactly once inside the measured interval")
        if front <= 0 or front == pid:
            raise RuntimeError(f"Click {i} lacked a confirmed background receiver")
        if (directory / "foreground").read_text() != "no":
            raise RuntimeError(f"Fixture came to the foreground before click {i} finished")
        if not re.search(rf"Confirmed stamp {i}(?![0-9])", output):
            raise RuntimeError(f"Click {i} was missing from the returned state")
        samples.append(dict(target=target, effect_ms=(received - start) / 1e6,
                            confirmation_ms=(end - received) / 1e6, total_ms=(end - start) / 1e6))
    measured = samples[4:]
    medians = {}
    for target in ("id", "pt"):
        timings = [sample for sample in measured if sample["target"] == target]
        medians[target] = {key: statistics.median(sample[key] for sample in timings)
                           for key in ("effect_ms", "confirmation_ms", "total_ms")}
    return dict(rows=int(os.environ["FRONT_DESK_BENCH_ROWS"]), layout=os.environ["FRONT_DESK_BENCH_LAYOUT"],
                became_foreground=False,
                medians=medians, warmup=samples[:4], samples=measured)


if __name__ == "__main__":
    computer, app_path, directory_path = sys.argv[1:]
    with subprocess.Popen([computer, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True) as server:
        try:
            print(json.dumps(benchmark(server, app_path, Path(directory_path)), indent=2))
        finally:
            server.stdin.close()
