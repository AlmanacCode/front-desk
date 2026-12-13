# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors
"""Separate visible window activations from sampled keyboard ownership."""

from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import json
from pathlib import Path
import subprocess
import threading
import time


def sample_keyboard(cli, stop):
    samples = []
    while not stop.is_set():
        # doctor can report other setup problems while keyboard telemetry is valid.
        report = subprocess.run(
            [cli, "--json", "doctor"], capture_output=True, timeout=5, check=False
        )
        if report.returncode not in (0, 69):
            report.check_returncode()
        safety = json.loads(report.stdout)["safety"]
        samples.append((time.time(), safety["keyboard"]))
        stop.wait(0.5)
    return samples


@contextmanager
def observe(cli):
    stats = {}
    stop = threading.Event()
    with (
        subprocess.Popen(
            ["swift", Path(__file__).with_name("native-focus.swift")],
            stdout=subprocess.PIPE,
            text=True,
        ) as monitor,
        ThreadPoolExecutor(max_workers=1) as pool,
    ):
        try:
            ready = monitor.stdout.readline().strip()
            if ready not in ("ready", "ready panels"):
                raise RuntimeError("Start with Preview and TextEdit in the background.")
            sample = pool.submit(sample_keyboard, cli, stop)
            yield stats
            if monitor.poll() is not None:
                raise RuntimeError("Activation observer stopped unexpectedly")
        finally:
            stop.set()
            monitor.terminate()
        events = monitor.communicate(timeout=5)[0].splitlines()
        samples = sample.result()
        boundary = stats["agentStart"]
        stats["panelMonitor"] = ready == "ready panels" and not any(
            line.endswith(" panel-unavailable") for line in events
        )
        for phase, before in [("setup", True), ("agent", False)]:
            phase_events = [
                s for s in events if (float(s.split()[0]) < boundary) == before
            ]
            keys = [(t, k) for t, k in samples if (t < boundary) == before]
            # A missing reading and a confirmed focus mismatch both fail, but
            # require different fixes. Record no keystrokes or window titles.
            exceptions = [
                {"secondsFromAgentStart": round(t - boundary, 3), "state": k}
                for t, k in keys
                if k != "yours"
            ]
            stats[phase] = {
                "activations": [s for s in phase_events if " panel-" not in s],
                "sharedPanelEvents": [
                    {"secondsFromAgentStart": round(float(t) - boundary, 4), "event": event}
                    for t, event in (s.split() for s in phase_events)
                    if event.startswith("panel-")
                ],
                "keyboardSamples": len(keys),
                "keyboardExceptions": len(exceptions),
                "keyboardExceptionSamples": exceptions,
            }
