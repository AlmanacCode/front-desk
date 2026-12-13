# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors
"""Three independent, deterministic MCP clients. No model or personal data."""

from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
import json
import os
from pathlib import Path
import re
import runpy
import statistics
import subprocess
import time


def exercise(ctx, url, executable, cli, seconds):
    transport = runpy.run_path(str(Path(__file__).with_name("transport.py")))
    owner = ctx.pages[0]
    owner.goto(url + "/login")
    worker = (
        ctx.service_workers[0]
        if ctx.service_workers
        else ctx.wait_for_event("serviceworker")
    )
    active = "chrome.tabs.query({active:true}).then(t=>t[0].id)"
    original = worker.evaluate(active)
    worker.evaluate("""() => {
        globalThis.switches = [];
        chrome.tabs.onActivated.addListener(e => switches.push([e.tabId, Date.now()]));
        globalThis.focusRequests = [];
        const update = chrome.tabs.update.bind(chrome.tabs);
        chrome.tabs.update = (id, options, ...args) => {
            if (options?.active) focusRequests.push([id, Date.now()]);
            return update(id, options, ...args);
        };
    }""")
    for _ in range(50):
        if (
            str(original)
            in subprocess.run(
                [executable, "tabs"], capture_output=True, text=True, timeout=5
            ).stdout
        ):
            break
        time.sleep(0.1)
    else:
        raise RuntimeError("Dev bridge unavailable")
    env = {
        k: v
        for k, v in os.environ.items()
        if k
        not in {
            "T3CODE_THREAD_ID",
            "CODEX_THREAD_ID",
            "CLAUDE_CODE_SESSION_ID",
            "COMPUTER_SESSION",
            "ANTIGRAVITY_CONVERSATION_ID",
        }
    }
    draft = owner.get_by_label("Draft")
    clients = []
    fields = []
    timings = []
    with ExitStack() as stack, ThreadPoolExecutor(max_workers=3) as pool:
        for i in range(3):
            with ctx.expect_page() as opened:
                output = cli("tab", "new", url + f"/invoice?task={i}")
            tab = int(re.search(r"Tab (\d+):", output)[1])
            cli("end")
            fields.append(opened.value.get_by_label("Memo"))
            client = stack.enter_context(
                transport["MCP"](transport["CLI"](executable, env))
            )
            client.js(f"const t=computer.tab({tab})")
            clients.append(client)
        draft.focus()
        owner.evaluate("""() => {
            window.inputStats = {downs:0, inputs:0, blur:0};
            const field = document.querySelector("input");
            field.onkeydown = () => inputStats.downs++;
            field.oninput = () => inputStats.inputs++;
            field.onblur = () => inputStats.blur++;
        }""")
        start = time.monotonic()
        n = 0
        while time.monotonic() - start < seconds:
            expected = [f"client-{i}-round-{n}" for i in range(3)]
            writes = [
                pool.submit(
                    c.js,
                    "t.run("
                    + json.dumps(
                        [
                            dict(op="fill", target="Memo", value=value),
                            dict(
                                op="check" if n % 2 == 0 else "uncheck",
                                target="Reviewed",
                            ),
                            dict(op="read", what="title"),
                        ]
                    )
                    + ")",
                )
                for c, value in zip(clients, expected, strict=True)
            ]
            owner.mouse.move(200 + n % 300, 300)
            owner.mouse.wheel(0, 20 if n % 2 == 0 else -20)
            owner.keyboard.type("x")
            for future in writes:
                text, timing = future.result()
                assert "Invoice" in text, text
                timings.append(timing["wall_ms"])
            n += 1
            assert [f.input_value() for f in fields] == expected
            assert all(
                p.get_by_label("Reviewed").is_checked() == bool(n % 2)
                for p in ctx.pages[1:]
            )
            value = draft.input_value()
            active_id = worker.evaluate(active)
            switches = worker.evaluate("switches")
            if value != "x" * n or active_id != original or switches:
                raise AssertionError(
                    {
                        "round": n,
                        "draftLength": len(value),
                        "draftCorrect": value == "x" * n,
                        "events": owner.evaluate("inputStats"),
                        "active": active_id,
                        "owner": original,
                        "switches": switches,
                        "focusRequests": worker.evaluate("focusRequests"),
                    }
                )
            if n % 30 == 1:
                rows = subprocess.check_output(
                    ["ps", "-axo", "rss,%cpu,comm"], text=True
                )
                dev = [
                    r.split(None, 2)
                    for r in rows.splitlines()
                    if "/Front Desk Dev.app/" in r
                ]
                print(
                    json.dumps(
                        dict(
                            rounds=n,
                            elapsed=round(time.monotonic() - start, 2),
                            rssKiB=sum(int(r[0]) for r in dev),
                            cpu=sum(float(r[1]) for r in dev),
                            processes=len(dev),
                        )
                    ),
                    flush=True,
                )
            owner.wait_for_timeout(800)
        for c in clients:
            c.js("computer.end()")
        print(
            "Endurance passed",
            n,
            "rounds",
            len(timings),
            "transactions, median ms",
            statistics.median(timings),
            flush=True,
        )
