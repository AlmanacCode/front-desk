# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors
"""Three independent Codex sessions in one disposable Chrome profile."""

from concurrent.futures import ThreadPoolExecutor
from itertools import pairwise
import json
from pathlib import Path
import re
import runpy
import subprocess
import time

from PIL import Image, ImageChops

ROWS = [
    "Web Gateway Orders Queue Worker",
    "Mobile Login Policy Tokens Vault",
    "Events Filter Batch Store Metrics",
]
DIAGRAM = f"""Read this specification. Draw a three-row architecture diagram in Excalidraw with
15 labeled rectangles and 12 bound arrows connecting neighbors left to right in each row.
Rows: {" / ".join(ROWS)}. Move Policy down 40px keeping connections, group each row,
and export all as PNG once using the UI. Dismiss dialogs and leave the canvas open.
Use JS loops to batch steps with tab.run. For each node key r, drag, key Enter, type,
Escape. For arrows key a then drag between points 5px outside rectangle edges. Avoid
the properties panel at x<225. Verify visually with tab.screenshot(). An export preview
does not prove download. Don't retry an uncertain save."""
BOARD = """Sign the canvas from left to right with a long stroke, use the Actions hover
menu to print a test receipt, scroll the timeline both right and down and drag Order 271
into Dispatched. Verify each result. Inspect the canvas with tab.screenshot()."""
LIST = """In TodoMVC add these tasks in order: Ship A, Ship B, Review B, Ship C.
Rename Ship B to Pack B via double click. Complete only Ship A and Pack B.
Delete Review B, verify the Completed filter, return to All and verify after reload."""


def diagram_checks(scene):
    elements = [e for e in scene if not e["isDeleted"]]
    boxes = {e["id"]: e for e in elements if e["type"] == "rectangle"}
    labels = {e["text"]: e.get("containerId") for e in elements if e["type"] == "text"}
    arrows = [e for e in elements if e["type"] == "arrow"]
    rows = [row.split() for row in ROWS]
    named = len(boxes) == len(labels) == 15 and set(labels.values()) == set(boxes)
    if not named or set(labels) != set(" ".join(ROWS).split()):
        return {"namedBoxes": False}
    edges = {
        (
            (e.get("startBinding") or {}).get("elementId"),
            (e.get("endBinding") or {}).get("elementId"),
        ): e
        for e in arrows
    }
    expected = {(labels[a], labels[b]) for row in rows for a, b in pairwise(row)}
    groups = []
    layout = all(
        max(boxes[labels[n]]["y"] + boxes[labels[n]]["height"] for n in above)
        < min(boxes[labels[n]]["y"] for n in below)
        for above, below in pairwise(rows)
    )
    for row in rows:
        nodes = [boxes[labels[n]] for n in row]
        layout &= all(a["x"] + a["width"] < b["x"] for a, b in pairwise(nodes))
        layout &= all(
            abs(e["y"] - nodes[0]["y"] - (40 if n == "Policy" else 0)) <= 1
            for n, e in zip(row, nodes, strict=True)
        )
        ids = {e["id"] for e in nodes}
        members = (
            nodes
            + [e for e in elements if e.get("containerId") in ids]
            + [e for (a, b), e in edges.items() if a in ids]
        )
        groups.append(set.intersection(*(set(e["groupIds"]) for e in members)))
    return dict(
        namedBoxes=named,
        boundArrows=len(arrows) == 12 and set(edges) == expected,
        grouped=all(len(g) == 1 for g in groups) and len(set.union(*groups)) == 3,
        layout=layout,
    )


def exported_diagram(path):
    with Image.open(path) as image:
        image.load()
        # Reject previews consisting of a blank sheet or a tiny icon.
        rgb = image.convert("RGB")
        bg = Image.new("RGB", rgb.size, rgb.getpixel((0, 0)))
        bounds = ImageChops.difference(rgb, bg).getbbox()
        if not bounds:
            return False
        x, y, right, bottom = bounds
        return image.format == "PNG" and right - x > 400 and bottom - y > 150


def exercise(ctx, url, executable, cli, out):
    out = out.resolve()
    out.mkdir(mode=0o700, parents=True, exist_ok=False)
    bench = runpy.run_path(str(Path(__file__).with_name("code-mode.py")))
    worker = (
        ctx.service_workers[0]
        if ctx.service_workers
        else ctx.wait_for_event("serviceworker")
    )
    owner = ctx.pages[0]
    owner.goto(url + "/login")
    active = "chrome.tabs.query({active:true}).then(t=>t[0].id)"
    original = worker.evaluate(active)
    worker.evaluate("""() => {
      globalThis.activations = [];
      chrome.tabs.onActivated.addListener(({tabId}) => activations.push({tabId,at:Date.now()}));
    }""")
    for _ in range(50):
        tabs = subprocess.run(
            [executable, "tabs"], capture_output=True, text=True, timeout=5
        )
        if str(original) in tabs.stdout:
            break
        time.sleep(0.1)
    else:
        raise RuntimeError("Profile not connected")
    jobs = {}
    for name, address, task in [
        ("diagram", "https://excalidraw.com/", DIAGRAM),
        ("board", url + "/board", BOARD),
        ("list", "https://demo.playwright.dev/todomvc/", LIST),
    ]:
        with ctx.expect_page() as opened:
            text = cli("tab", "new", address)
        tab = int(re.search(r"Tab (\d+):", text)[1])
        page = opened.value
        page.wait_for_load_state("domcontentloaded")
        page.locator("canvas" if name != "list" else "input").first.wait_for(
            timeout=20000
        )
        jobs[name] = (
            page,
            tab,
            f"""Use only front_desk MCP js on computer.tab({tab}).
{task}
Real UI gestures only. No eval, scripts in page, clipboard, imports, other tabs or apps.
Use tab.run with op drag from and to [x,y], click target [x,y] count, key keys, type text.
Keep tabs open. Omit timeout_ms. Report the observed result.""",
        )
        cli("end")
    diagram, board, todo = (job[0] for job in jobs.values())
    downloads = []
    diagram.on("download", downloads.append)
    draft = owner.get_by_label("Draft")
    draft.focus()
    typed = ""
    samples = []
    start = time.monotonic()
    with ThreadPoolExecutor(max_workers=3) as pool:
        runs = {
            name: pool.submit(
                bench["mcp_trial"],
                str(executable),
                prompt,
                out / (name + ".jsonl"),
                480,
            )
            for name, (_, _, prompt) in jobs.items()
        }
        while not all(run.done() for run in runs.values()):
            owner.mouse.move(200 + len(typed) % 350, 300)
            owner.mouse.wheel(0, 20)
            owner.keyboard.type("x")
            typed += "x"
            if len(typed) % 5 == 1:
                procs = subprocess.check_output(
                    ["ps", "-axo", "rss,%cpu,comm"], text=True
                )
                rows = [
                    line.split(None, 2)
                    for line in procs.splitlines()
                    if "/Front Desk Dev.app/" in line
                ]
                samples.append(
                    dict(
                        seconds=round(time.monotonic() - start, 2),
                        rssKiB=sum(int(r[0]) for r in rows),
                        cpu=sum(float(r[1]) for r in rows),
                        processes=len(rows),
                    )
                )
            owner.wait_for_timeout(200)
        reports = {name: run.result() for name, run in runs.items()}
    scene = json.loads(diagram.evaluate('localStorage.getItem("excalidraw")') or "[]")
    (out / "scene.json").write_text(json.dumps(scene))
    for i, d in enumerate(downloads):
        d.save_as(out / f"export-{i}.png")
    png = out / "export-0.png"
    # Check persistence even when the model assumes a browser shortcut worked.
    todo.reload(wait_until="domcontentloaded")
    todo.locator(".todo-list li").first.wait_for()
    items = todo.locator(".todo-list li")
    checks = {
        **diagram_checks(scene),
        "export": len(downloads) == 1 and exported_diagram(png),
        "signed": "Signed" in board.locator("output").inner_text(),
        "receipt": "Printed" in board.locator("output").inner_text(),
        "moved": board.locator("#done > #ticket").count() == 1,
        "scrolled": board.locator("aside").evaluate("e=>e.scrollLeft>0&&e.scrollTop>0"),
        "tasks": items.locator("label").all_text_contents()
        == ["Ship A", "Pack B", "Ship C"],
        "completed": todo.locator(".todo-list li.completed label").all_text_contents()
        == ["Ship A", "Pack B"],
        "draft": bool(typed) and draft.input_value() == typed,
        "owner": worker.evaluate(active) == original
        and not worker.evaluate("activations"),
        "tools": all(
            r["code"] == 0
            and not r["timeout"]
            and r["arm_tool_calls"] == r["tool_calls"] > 0
            for r in reports.values()
        ),
    }
    report = dict(
        observed=checks,
        activations=worker.evaluate("activations"),
        samples=samples,
        ownerKeys=len(typed),
        agents=reports,
        picker=diagram.evaluate("typeof showSaveFilePicker"),
    )
    (out / "result.json").write_text(json.dumps(report, indent=2))
    print(checks)
    for name, (_, tab, _) in jobs.items():
        cli("tab", str(tab), "screenshot", "--out", str(out / (name + ".jpg")))
    cli("end")
    assert all(checks.values()), checks
