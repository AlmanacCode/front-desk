#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors
"""Measure successful warm calls on a disposable Calculator window."""

import argparse
import json
import math
import os
import re
import select
import statistics
import subprocess
import sys
import time
import uuid

STATE = "calc.getAXState()"
SELECT_APP = 'var calc = computer.app("Calculator")'
TRACE = re.compile(r"([a-z-]+) ([0-9]+) (ns|us|ms)")
DISPLAY = re.compile(r"Value: ([0-9]+), Description: main display")


def clock():
    return time.clock_gettime_ns(time.CLOCK_UPTIME_RAW)


def measured(started, stderr=""):
    trace = {"wall_ms": (clock() - started) / 1_000_000}
    for name, value, unit in TRACE.findall(stderr):
        value = int(value)
        if name == "entry" and unit == "ns":
            trace["spawn_to_main_ms"] = (value - started) / 1_000_000
        elif unit in ("us", "ms"):
            trace[name.replace("-", "_") + "_ms"] = value / (1000 if unit == "us" else 1)
    return trace


class CLI:
    def __init__(self, computer, env):
        self.computer = computer
        self.env = env

    def run(self, *command, batch=None):
        started = clock()
        process = subprocess.run(
            [self.computer, "--json", *command], env=self.env,
            input=batch, text=True, capture_output=True, timeout=60,
        )
        sample = measured(started, process.stderr)
        result = json.loads(process.stdout) if process.stdout else {}
        if process.returncode or not result or result.get("ok") is False:
            problem = (result.get("problem") or {}).get("type", "no result")
            raise RuntimeError(f"CLI call failed ({process.returncode}, {problem})")
        return result["output"], sample

    def js(self, code):
        return self.run("js", code)


class MCP:
    def __init__(self, cli):
        self.cli = cli
        self.id = 0

    def __enter__(self):
        self.process = subprocess.Popen(
            [self.cli.computer, "mcp"], env=self.cli.env,
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
        )
        try:
            self.request("initialize", {
                "protocolVersion": "2025-11-25", "capabilities": {},
                "clientInfo": {"name": "front-desk-benchmark", "version": "1"},
            })
            self.write({"method": "notifications/initialized"})
            return self
        except BaseException:
            self.close()
            raise

    def __exit__(self, *_):
        self.close()

    def close(self):
        self.process.stdin.close()
        try:
            self.process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()
        self.process.stdout.close()

    def write(self, request):
        self.process.stdin.write(json.dumps({"jsonrpc": "2.0", **request}) + "\n")
        self.process.stdin.flush()

    def request(self, method, params):
        self.id += 1
        self.write({"id": self.id, "method": method, "params": params})
        stdout = self.process.stdout
        if not select.select([stdout], [], [], 60)[0]:
            raise RuntimeError("MCP reply timed out")
        response = json.loads(stdout.readline())
        if response.get("id") != self.id or "error" in response:
            raise RuntimeError("Unexpected MCP reply")
        return response["result"]

    def js(self, code):
        started = clock()
        result = self.request("tools/call", {"name": "js", "arguments": {"code": code}})
        sample = measured(started)
        if result.get("isError"):
            codes = [
                match[1]
                for block in result["content"]
                if (match := re.match(r"^\[([a-z_]+)\]", block.get("text", "")))
            ]
            raise RuntimeError(f"MCP tool call failed ({', '.join(codes) or 'unclassified'})")
        return "\n".join(block["text"] for block in result["content"] if block["type"] == "text"), sample


def calculator(app):
    if not re.search(r'^Window ".*" in Calculator\.$', app, re.MULTILINE):
        raise RuntimeError("No Calculator window selected")
    require_display(app, "0")
    seven = re.search(r"^\s*(\d+) button 7, Description: seven", app, re.MULTILINE)
    clear = re.search(r"^\s*(\d+) button (?:all )?clear, Description: clear", app, re.MULTILINE)
    if not seven or not clear:
        raise RuntimeError("Missing Calculator buttons")
    return seven[1], clear[1]


def require_display(output, value):
    if DISPLAY.findall(output) != [value]:
        raise RuntimeError(f"Calculator did not show the expected value {value}")


def sample(rows, action, call, expected=None):
    output, timings = call
    if expected is not None:
        require_display(output, expected)
    entry = {"action": action, "at": time.time(), "bytes": len(output.encode()), **timings}
    rows.append(entry)
    print(json.dumps(entry), flush=True)


def sequence(cli, rows, repetitions):
    """Time one complete read, five presses and final read, then verify outside the timer."""
    for i in range(repetitions):
        digit, result = ("seven", "42") if i % 2 == 0 else ("eight", "48")
        code = """
        {
          const app = computer.app("Calculator");
          const buttons = app.elements().filter(el => el.role === "button");
          for (const name of ["clear", "%s", "multiply", "six", "equals"]) {
            const button = buttons.find(el => [el.title, el.description].some(
              s => s.toLowerCase() === name || s.toLowerCase() === "all " + name));
            if (!button) throw Error(name);
            app.click(button);
          }
          app.state({full: true});
        }
        """ % digit
        call = cli.js(code)
        if DISPLAY.findall(call[0])[-1:] != [result]:
            raise RuntimeError("Missing or incorrect final Calculator display")
        require_display(cli.run("state", "--full")[0], result)
        sample(rows, "sequence", call)


def benchmark(cli, mode, repetitions, rows, js=None):
    if js is not None:
        app, _ = js(SELECT_APP)
    else:
        app, _ = cli.run("app", "Calculator")
    seven, clear = calculator(app)
    for _ in range(repetitions):
        sample(rows, "state", js(STATE) if js is not None else cli.run("state"))
    for _ in range(repetitions):
        if js is not None:
            sample(rows, "click", js(f"calc.click({seven})"), "7")
            sample(rows, "click", js(f"calc.click({clear})"), "0")
        elif mode == "batch":
            sample(rows, "two_clicks", cli.run(batch=f"click {seven}\nclick {seven}\n"), "77")
            require_display(cli.run("click", clear)[0], "0")
        else:
            sample(rows, "click", cli.run("click", seven), "7")
            sample(rows, "click", cli.run("click", clear), "0")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("computer", help="path to the installed Dev computer CLI")
    parser.add_argument("--mode", choices=("cli", "batch", "js", "mcp", "sequence"), default="cli")
    parser.add_argument("--repetitions", type=int, default=20)
    args = parser.parse_args()
    if args.repetitions < 1:
        parser.error("--repetitions must be positive")
    env = dict(os.environ, T3CODE_THREAD_ID=f"front-desk-transport-{uuid.uuid4()}", FRONT_DESK_TIMING="1")
    cli = CLI(args.computer, env)
    rows = []
    try:
        if args.mode == "sequence":
            sequence(cli, rows, args.repetitions)
        elif args.mode == "mcp":
            with MCP(cli) as mcp:
                benchmark(cli, args.mode, args.repetitions, rows, js=mcp.js)
        else:
            benchmark(cli, args.mode, args.repetitions, rows, js=cli.js if args.mode == "js" else None)
    finally:
        cli.run("end")
    for action in sorted({row["action"] for row in rows}):
        samples = [row for row in rows if row["action"] == action]
        for key in samples[0]:
            if not key.endswith("_ms"):
                continue
            values = sorted(row[key] for row in samples)
            p90 = values[math.ceil(0.9 * len(values)) - 1]
            print(f"{args.mode} {action} {key}: n={len(values)}, median={statistics.median(values):.2f}, "
                  f"p90={p90:.2f}", file=sys.stderr)


if __name__ == "__main__":
    main()
