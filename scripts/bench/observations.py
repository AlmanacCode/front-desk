# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors
"""Check the images that reach an MCP client and profile repeated browser reads."""

import base64
from io import BytesIO
import os
from pathlib import Path
import runpy
import statistics
import subprocess

from PIL import Image


def memory():
    rows = subprocess.check_output(["ps", "-axo", "rss,comm"], text=True).splitlines()
    return sum(int(row.split()[0]) for row in rows if "/Front Desk Dev.app/" in row)


def exercise(CLI, tab, image, samples):
    transport = runpy.run_path(str(Path(__file__).with_name("transport.py")))
    with transport["MCP"](transport["CLI"](CLI, os.environ.copy())) as client:

        def observe(code):
            return client.request(
                "tools/call", {"name": "js", "arguments": {"code": code}}
            )

        result = observe(
            f"const boardTab=computer.tab({tab}); boardTab.screenshot({{region:[0,110,200,90]}})"
        )
        assert not result.get("isError"), str(result)[:300]
        images = [b for b in result["content"] if b["type"] == "image"]
        assert len(images) == 1
        jpeg = base64.b64decode(images[0]["data"])
        assert jpeg.startswith(b"\xff\xd8") and len(jpeg) < image.stat().st_size
        with Image.open(BytesIO(jpeg)) as crop:
            assert crop.size == (200, 90)
            # The stroke crosses the center of this rectangle on the signature pad.
            assert crop.convert("L").crop((90, 32, 100, 42)).getextrema()[0] < 180
        print("JPEG bytes, full and cropped", image.stat().st_size, len(jpeg))
        assert "200x90" in result["content"][0]["text"]
        assert observe("boardTab.screenshot({region:[0,0,50000,90]})").get("isError")
        muted = observe("boardTab.screenshot({emit:false}); nodeRepl.write('done')")
        assert not muted.get("isError") and not any(
            x["type"] == "image" for x in muted["content"]
        )
        if samples:
            reads = []
            for _ in range(20):
                client.js('nodeRepl.write(boardTab.read("title"))')
            rss = [memory()]
            for i in range(samples):
                title, timing = client.js('nodeRepl.write(boardTab.read("title"))')
                assert "Dispatch board" in title, title
                reads.append(timing["wall_ms"])
                if (i + 1) % 100 == 0:
                    rss.append(memory())
            print(
                "MCP reads",
                len(reads),
                "median ms",
                statistics.median(reads),
                "Dev RSS KiB",
                rss,
            )
        client.request("tools/call", {"name": "js_reset", "arguments": {}})


def stroke(page, cli, prefix):
    import json

    page.evaluate("""() => {
        window.events = [];
        for (const type of ["pointerdown","pointermove","pointerup","lostpointercapture"]) {
            document.querySelector("canvas").addEventListener(type, e => {
                if (e.isTrusted && (type !== "pointermove" || e.buttons)) {
                    events.push([type,e.clientX,e.clientY,e.shiftKey,e.timeStamp]);
                }
            });
        }
    }""")
    path = [[10, 120], [70, 180], [120, 120], [190, 180]]
    action = dict(op="drag", path=path, modifiers=["Shift"], holdMs=120)
    for bad, reason in [
        (dict(path=path + [[1]]), "points"),
        (dict(modifiers=["unknown"]), "modifiers"),
        (dict(holdMs=2001), "milliseconds"),
    ]:
        cli(*prefix, "run", json.dumps([{**action, **bad}]), failure=reason)
        assert page.evaluate("events.length") == 0
    cli(*prefix, "run", json.dumps([action]))
    events = page.evaluate("events")
    assert [e[0] for e in events] == [
        "pointerdown",
        *["pointermove"] * 3,
        "pointerup",
        "lostpointercapture",
    ], events
    assert [e[1:3] for e in events[:4]] == path and all(e[3] for e in events[:5]), (
        events
    )
    assert events[1][4] - events[0][4] >= 115
    page.mouse.move(100, 150)
    assert page.evaluate("events.length") == len(events)
