# /// script
# dependencies = ["playwright", "reportlab", "pillow"]
# ///
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors
"""Exercise the real Dev bridge with a temporary Chrome profile and cookie-gated site."""

import argparse
import base64
import hashlib
import json
import os
import runpy
import subprocess
import tempfile
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from playwright.sync_api import sync_playwright

EXT = Path(__file__).resolve().parents[2] / "Extension"
HELPERS = Path("/Applications/Front Desk Dev.app/Contents/Helpers")
CLI = HELPERS / "computer"
INVOICE = b"FD-271 total 42"


class Site(BaseHTTPRequestHandler):
    def do_PUT(self):
        path = self.path.split("/private-key?", 1)[0]
        if path not in ("/parts", "/gap", "/resume") or "bench=allowed" not in self.headers.get("Cookie", ""):
            self.send_error(403)
            return
        if self.headers.get("Content-Length") != "1":
            self.send_error(400)
            return
        self.server.parts.append((path, self.headers.get("Content-Range"), self.rfile.read(1)))
        stored = sum(part[0] == path for part in self.server.parts)
        if path == "/resume" and stored < len(INVOICE):
            self.send_response(308)
            self.send_header("Range", f"bytes=0-{stored - 1}")
        else:
            self.send_response(204)
        self.end_headers()

    def do_POST(self):
        if self.path != "/receipt" or "bench=allowed" not in self.headers.get("Cookie", ""):
            self.send_error(403)
            return
        size = int(self.headers.get("Content-Length", "0"))
        if size != len(INVOICE):
            self.send_error(400)
            return
        digest = hashlib.sha256(self.rfile.read(size)).hexdigest()
        self.server.receipts.append(digest)
        self.send_response(201)
        self.send_header("Content-Type", "text/plain")
        self.end_headers()
        self.wfile.write(f"Stored {digest}".encode())

    def do_GET(self):
        if self.path == "/login":
            self.send_response(200)
            self.send_header(
                "Set-Cookie", "bench=allowed; HttpOnly; SameSite=Strict; Path=/"
            )
            body = b"<title>Profile active</title><a href='/invoice'>View invoice</a><input aria-label='Draft'>"
        elif "bench=allowed" not in self.headers.get("Cookie", ""):
            self.send_error(403)
            return
        elif self.path in ("/board", "/orders", "/refund"):
            self.send_response(200)
            body = Path(__file__).with_name(self.path[1:] + ".html").read_bytes()
        elif self.path == "/redirect":
            self.send_response(302)
            self.send_header("Location", "/invoice")
            self.end_headers()
            return
        elif self.path == "/download":
            self.send_response(200)
            self.send_header(
                "Content-Disposition", 'attachment; filename="invoice.txt"'
            )
            self.end_headers()
            self.wfile.write(INVOICE)
            return
        else:
            if self.path == "/slow":
                time.sleep(0.8)
            self.send_response(200)
            body = b"""<title>Invoice</title><h1>Invoice FD-271</h1><a href="/download" download>Download invoice</a>
            <button onclick="this.remove()">Duplicate</button><button onclick="this.remove()">Duplicate</button>
            <label>Receipt <input type=file onchange="this.files[0].text().then(t=>document.querySelector('output').textContent=t)"></label>
            <output></output><label>Memo <input type=text></label>
            <label><input type=checkbox>Reviewed</label>
            <button onclick="this.textContent='Saved'">Save memo</button>"""
        self.send_header("Content-Type", "text/html")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)


def cli(*args, failure=None):
    start = time.monotonic()
    result = subprocess.run([CLI, *args], capture_output=True, text=True, timeout=30)
    print(
        args[2] if len(args) > 2 and args[1].isdigit() else args[0],
        round((time.monotonic() - start) * 1000),
        "ms",
    )
    if failure:
        assert result.returncode and failure in result.stderr, result
    else:
        assert not result.returncode, result.stderr
    return result.stdout


def exercise_agent(tab, page, out, owner_state):
    # Use the same ephemeral CLI, review policy and metrics as the native tasks.
    bench = runpy.run_path(str(Path(__file__).with_name("code-mode.py")))
    out.mkdir(mode=0o700, parents=True, exist_ok=False)
    trace = out / "board.jsonl"
    prompt = f"""Use only the front_desk MCP js tool on computer.tab({tab}), an isolated test tab.
On its Dispatch board, draw a stroke across the signature pad from left to right.
Use the Actions hover menu to print the receipt. Drag Order 271 into Dispatched.
Verify all three outcomes and leave the tab open. Do not touch other tabs or apps.
You can use tab.eval for read-only geometry. Use real gestures for actions, never page scripts.
tab.run accepts hover (target label or [x,y]), click (target), drag (from and to points),
waitFor (text), and read (what). Coordinates are viewport CSS pixels."""
    report = bench["mcp_trial"](str(CLI), prompt, trace)
    results = {
        **owner_state(out),
        "ink": page.evaluate("pen.getImageData(0,0,200,90).data.some(a=>a)"),
        "drop": page.locator("#done > #ticket").count() == 1,
        "printed": "Printed" in page.locator("output").text_content(),
    }
    report["observed"] = results
    (out / "result.json").write_text(json.dumps(report, indent=2))
    print("Agent", report["seconds"], results)
    assert report["code"] == 0 and not report["timeout"] and all(results.values())
    assert report["arm_tool_calls"] == report["tool_calls"] > 0


def exercise_public(prefix, page, check_active):
    """Optional network trials. Use no credentials or personal content."""

    def run(*steps):
        return cli(*prefix, "run", json.dumps(steps))

    for url, label, path, heading in [
        (
            "https://docs.python.org/3/",
            "Library Reference",
            "**/library/*",
            "standard library",
        ),
        (
            "https://en.wikipedia.org/wiki/Computer",
            "Computer science",
            "**/wiki/Computer_science",
            "Computer science",
        ),
    ]:
        cli(*prefix, "goto", url)
        run(
            dict(op="click", target={"role": "link", "name": label, "index": 0}),
            dict(op="wait", selector="h1", timeoutMs=4000),
        )
        page.wait_for_url(path)
        assert heading.lower() in page.locator("h1").first.inner_text().lower()
        cli(*prefix, "back")
        assert page.evaluate("location.href") == url
        check_active(label)
        print("Verified", label)

    cli(*prefix, "goto", "https://demo.playwright.dev/todomvc/")
    value = "Restock order 271"
    run(
        dict(op="fill", target="What needs to be done?", value=value, enter=True),
        dict(op="wait", text=value, timeoutMs=2500),
    )
    assert page.locator("li").filter(has_text=value).count() == 1
    run(dict(op="check", target=value))
    cli(*prefix, "reload")
    page.locator("li.completed").filter(has_text=value).wait_for()
    check_active("TodoMVC")
    print("Verified TodoMVC")


def exercise_takeover(page, prefix, field, wrong, kind, *, activate=None):
    before = f"before-{kind}"
    if activate:
        # Observe the first selector lookup so activation cannot race ahead of the wait.
        page.evaluate("""() => {
          const query = document.querySelector.bind(document);
          document.querySelector = selector => {
            if (selector === "#continue-now") {
              window.waitStarted = true;
              delete document.querySelector;
            }
            return query(selector);
          };
        }""")
    steps = [
        dict(op="fill", target="Memo", value=before),
        dict(op="wait", selector="#continue-now") if activate else dict(op="wait", text="continue-now"),
        wrong,
    ]
    with subprocess.Popen(
        [CLI, *prefix, "run", json.dumps(steps)], stderr=subprocess.PIPE, text=True
    ) as proc:
        page.wait_for_function(
            'value => document.querySelector("input[type=text]").value === value', arg=before
        )
        if kind == "wheel":
            page.evaluate("""document.addEventListener("wheel", () => {
              document.body.insertAdjacentHTML("beforeend","<p>continue-now</p>")
            }, {once:true})""")
            page.mouse.wheel(0, 120)
        elif activate:
            # No continuation text or input. Selection alone must interrupt the wait.
            page.wait_for_function("window.waitStarted")
            activate()
        else:
            if kind == "key":
                field.focus()
                page.keyboard.type("PERSON")
            else:
                field.click()
            page.evaluate(
                'document.body.insertAdjacentHTML("beforeend","<p>continue-now</p>")'
            )
        _, error = proc.communicate(timeout=2 if activate else 10)
        assert proc.returncode and "user_acting" in error, error
        assert field.input_value() == before + ("PERSON" if kind == "key" else "")
    if not activate:
        page.evaluate("document.querySelector('p').remove()")


def exercise(ctx, folder, url, args):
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
      chrome.tabs.onActivated.addListener(({tabId}) => activations.push({tabId, at:Date.now()}));
    }""")

    def check_active(stage):
        current = worker.evaluate(active)
        assert (
            not page.is_closed()
            and current == original
            and not worker.evaluate("activations")
        ), (stage, original, current, tab, worker.evaluate("activations"))

    for _ in range(40):
        tabs = subprocess.run([CLI, "tabs"], capture_output=True, text=True, timeout=5)
        if str(original) in tabs.stdout and url + "/login" in tabs.stdout:
            break
        time.sleep(0.05)
    else:
        raise RuntimeError("Dev could not see the disposable profile")
    with ctx.expect_page() as opened:
        result = cli("tab", "new", url + "/login")
    page = opened.value
    page.wait_for_load_state()
    tab = worker.evaluate(
        "id => chrome.tabs.query({}).then(t => t.find(x => x.id !== id).id)", original
    )
    assert f"Tab {tab}:" in result
    check_active("new")
    prefix = ["tab", str(tab)]
    # Navigate by the visible link as well as by URL. Keep typing into the original
    # tab while the agent works in a second one in the same profile.
    draft = owner.get_by_label("Draft")

    def owner_state(out):
        events = worker.evaluate("activations")
        (out / "activations.json").write_text(json.dumps(events, indent=2))
        return {
            "originalTab": worker.evaluate(active) == original,
            "noTabSwitch": not events,
            "draftIntact": draft.input_value() == "Keep my draft",
        }

    draft.focus()
    invoice = [
        dict(op="click", target="View invoice"),
        dict(op="wait", text="FD-271"),
        dict(op="fill", target="Memo", value="Trip"),
        dict(op="click", target="Save memo"),
        dict(op="read", what="text"),
    ]
    with subprocess.Popen(
        [CLI, *prefix, "run", json.dumps(invoice)],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    ) as proc:
        owner.keyboard.type("Keep my draft", delay=15)
        output, error = proc.communicate(timeout=10)
        assert not proc.returncode and "Saved" in output, error
    field = page.get_by_label("Memo")
    assert field.input_value() == "Trip" and draft.input_value() == "Keep my draft"
    assert page.evaluate("location.href") == url + "/invoice"
    check_active("owner typing")
    cli(*prefix, "back")
    assert page.evaluate("location.href") == url + "/login"
    steps = [
        dict(op="goto", url=url + "/redirect"),
        dict(op="fill", target="Memo", value="Trip"),
        dict(op="click", target="Save memo"),
        dict(op="wait", text="Saved"),
        dict(op="read", what="text"),
    ]
    assert "Saved" in cli(*prefix, "run", json.dumps(steps))
    assert (
        page.evaluate("location.href") == url + "/invoice"
        and field.input_value() == "Trip"
    )
    # Chrome activates a background tab before showing its discard dialog.
    # An agent must be able to leave the draft intact and continue elsewhere.
    page.evaluate("""() => {
        window.onbeforeunload = e => { e.preventDefault(); e.returnValue = true; };
    }""")
    for args_to_try in [
        ["close"],
        ["run", json.dumps([dict(op="close")])],
        ["goto", url + "/board"],
        ["reload"],
        ["back"],
    ]:
        cli(*prefix, *args_to_try, failure="unsaved changes")
        check_active("guarded " + args_to_try[0])
        assert page.url == url + "/invoice" and field.input_value() == "Trip"
    page.evaluate("window.onbeforeunload = null")
    assert worker.evaluate(active) == original
    for command, path in [
        ("back", "/login"),
        ("forward", "/invoice"),
        ("reload", "/invoice"),
    ]:
        cli(*prefix, command)
        check_active(command)
        assert page.evaluate("location.href") == url + path
    cli(
        *prefix,
        "run",
        json.dumps([dict(op="click", target="Duplicate")]),
        failure="Several controls",
    )
    assert page.get_by_text("Duplicate", exact=True).count() == 2
    cli(
        *prefix,
        "run",
        json.dumps([dict(op="click", target={"css": "button"})]),
        failure="Several controls",
    )
    cli(
        *prefix,
        "run",
        json.dumps([dict(op="click", target={"css": "button", "index": 1})]),
    )
    assert page.get_by_text("Duplicate", exact=True).count() == 1
    assert page.locator("button").first.text_content() == "Duplicate"
    box = page.get_by_label("Reviewed")
    for op in ("check", "check", "uncheck"):
        cli(*prefix, "run", json.dumps([dict(op=op, target="Reviewed")]))
        check_active(op)
        assert box.is_checked() == (op == "check")
    # Only the verifier knows Chromium's path. The agent must attach the
    # completed download using Front Desk's file reference in one JS call.
    with page.expect_download() as download:
        cli(
            "js",
            f"""const invoiceTab = computer.tab({tab}, {{emit:false}});
            const file = invoiceTab.download("Download invoice");
            const inputs = invoiceTab.find("Receipt").filter(e => e.role === "button");
            if (inputs.length !== 1) throw Error("Ambiguous receipt input");
            invoiceTab.run([{{op:"upload",target:String(inputs[0].id),files:[file]}}]);""",
        )
    check_active("download")
    receipt = download.value.path()
    assert receipt.read_bytes() == INVOICE
    network = cli(*prefix, "network")
    assert f"Download [completed] invoice.txt ({len(INVOICE)} bytes) download:" in network
    assert str(receipt) not in network
    page.get_by_text(INVOICE.decode(), exact=True).wait_for()
    check_active("upload")

    # A controlled form can restore an old selection after Chrome accepts the
    # new one. Even identical metadata must not allow the next edit through.
    other = folder / "revised" / receipt.name
    other.parent.mkdir()
    other.write_bytes(INVOICE.replace(b"42", b"57"))
    os.utime(other, ns=(receipt.stat().st_atime_ns, receipt.stat().st_mtime_ns))
    page.evaluate("""() => {
        const input = document.querySelector("input[type=file]");
        const old = input.files;
        window.assignments = 0;
        input.onchange = () => {
            window.assignments++;
            queueMicrotask(() => { input.files = old; });
        };
    }""")
    memo = field.input_value()
    cli(
        *prefix,
        "run",
        json.dumps([
            dict(op="upload", target="Receipt", files=[str(other)]),
            dict(op="fill", target="Memo", value="Should not run"),
        ]),
        failure="Do not repeat the upload",
    )
    assert page.evaluate("window.assignments") == 1
    assert field.input_value() == memo
    assert page.evaluate("document.querySelector('input[type=file]').files[0].text()") == INVOICE.decode()
    check_active("unconfirmed upload")
    # An auto-upload field clears immediately. Only fresh corroborated feedback
    # allows the next action. Neither a stale receipt nor UI text alone suffices.
    page.evaluate("""() => {
        const input = document.querySelector("input[type=file]");
        const output = document.querySelector("output");
        input.onchange = async () => {
            window.assignments++;
            const body = input.files[0];
            input.value = "";
            const response = await fetch("/receipt", {method:"POST", body});
            output.textContent = await response.text();
        };
    }""")
    digest = hashlib.sha256(other.read_bytes()).hexdigest()
    upload = dict(op="upload", target="Receipt", file=str(other), receipt="Stored", timeoutMs=600)
    response = cli(*prefix, "run", json.dumps([upload]))
    assert f"Stored {digest}" in response
    assert page.evaluate("document.querySelector('input[type=file]').files.length") == 0
    forbidden = dict(op="fill", target="Memo", value="Should not run")
    cli(*prefix, "run", json.dumps([upload, forbidden]), failure="Do not repeat the upload")
    assert field.input_value() == memo and page.evaluate("window.assignments") == 3
    page.evaluate("""() => {
        document.querySelector("input[type=file]").onchange = () => {
            window.assignments++;
            document.querySelector("output").textContent = "Stored without a request";
        };
    }""")
    cli(*prefix, "run", json.dumps([upload, forbidden]), failure="Do not repeat the upload")
    assert field.input_value() == memo and page.evaluate("window.assignments") == 4
    check_active("auto-upload receipt")

    # A site may announce completion even when it skipped a chunk.
    page.evaluate("""() => {
        const input = document.querySelector("input[type=file]");
        input.value = "";
        const paths = ["/parts", "/gap", "/resume"];
        input.onchange = async () => {
            window.assignments++;
            const file = input.files[0];
            input.value = "";
            const path = paths.shift();
            for (let j = 0; j < file.size; ++j) {
                const i = path === "/resume" ? j : file.size - 1 - j;
                if (path === "/gap" && i === 2) continue;
                await fetch(path + "/private-key?token=test-secret", {method:"PUT", body:file.slice(i, i+1),
                    headers:{"Content-Range":`bytes ${i}-${i}/${file.size}`}});
            }
            document.querySelector("output").textContent = "Stored " + path;
        };
    }""")
    assert "Stored /parts" in cli(*prefix, "run", json.dumps([dict(upload, timeoutMs=2000)]))
    cli(*prefix, "run", json.dumps([upload, forbidden]), failure="Do not repeat the upload")
    assert field.input_value() == memo and page.evaluate("window.assignments") == 6
    assert "Stored /resume" in cli(*prefix, "run", json.dumps([dict(upload, timeoutMs=2000)]))
    network = cli(*prefix, "network")
    assert f"PUT [204] {url}" in network and "private-key" not in network and "test-secret" not in network
    check_active("chunked upload")
    cli(
        "parallel",
        json.dumps(
            [dict(tabId=tab, read="text"), dict(url=url + "/invoice", read="text")]
        ),
    )
    check_active("parallel")
    cli(
        "parallel",
        json.dumps(
            [dict(tabId=tab, steps=[dict(op="wait", text="absent", timeoutMs=70)])]
        ),
        failure="Some tabs did not finish",
    )
    assert not page.is_closed()
    wrong = dict(op="fill", target="Memo", value="wrong")
    cli(
        *prefix,
        "run",
        json.dumps([dict(op="goto", url=url + "/slow", timeoutMs=60), wrong]),
        failure="deadline_reached",
    )
    page.wait_for_url("**/slow")
    assert field.input_value() == ""
    cli(*prefix, "state")
    for kind in ("wheel", "key", "click"):
        exercise_takeover(page, prefix, field, wrong, kind)
        cli(*prefix, "state")
    cli(
        *prefix,
        "run",
        json.dumps(
            [
                dict(op="fill", target="Memo", value="continued"),
                dict(op="key", keys="Tab"),
            ]
        ),
    )
    assert field.input_value() == "continued" and owner.url == url + "/login"
    assert draft.input_value() == "Keep my draft"
    if destination := args.dispatch_out or args.manifest_out:
        cli(*prefix, "goto", url + "/orders")
        cli("end")
        preview = runpy.run_path(str(Path(__file__).with_name("preview.py")))
        preview["dispatch_trial"](page, tab, destination, owner_state, manifest=bool(args.manifest_out))
        check_active("PDF to order form")
        assert draft.input_value() == "Keep my draft"
        page.evaluate("localStorage.clear()")
    cli(*prefix, "goto", url + "/orders")
    for step, reason in [
        (
            dict(
                op="click",
                target={"name": "Dispatch", "near": "Order 271"},
                timeoutMs=90,
            ),
            "Timed out",
        ),
        (dict(op="click", target="Submit shipment"), "covered"),
        (dict(op="select", target="Carrier", value="Courier"), "enabled option"),
    ]:
        cli(
            *prefix,
            "run",
            json.dumps([step, dict(op="click", target="Archive")]),
            failure=reason,
        )
        assert page.locator("body").get_attribute("data-unwanted") is None
        assert page.get_by_label("Carrier").input_value() == "Choose"
    notes = "Dock 4 — leave with José"
    steps = [
        dict(op="select", target="Carrier", value="Express"),
        dict(op="fill", target="Instructions", value=notes),
        dict(op="click", target="Save draft"),
        dict(op="wait", text="Draft saved", timeoutMs=2000),
        dict(op="read", what="text"),
    ]
    assert "Draft saved" in cli(*prefix, "run", json.dumps(steps))
    cli(*prefix, "reload")
    assert page.get_by_label("Carrier").input_value() == "exp"
    assert page.get_by_label("Instructions").inner_text() == notes
    check_active("persisted draft")
    if args.public:
        exercise_public(prefix, page, check_active)
    cli(*prefix, "goto", url + "/board")
    image = folder / "board.jpg"
    cli(*prefix, "screenshot", "--out", str(image))
    assert image.read_bytes().startswith(b"\xff\xd8")
    check_active("board screenshot")
    cli(*prefix, "drag", "10,120", "180,175")
    assert "Signed" in page.locator("output").text_content()
    assert page.evaluate("pen.getImageData(90,32,10,10).data.some(a=>a)")
    observations = runpy.run_path(str(Path(__file__).with_name("observations.py")))
    observations["exercise"](CLI, tab, image, args.samples)
    check_active("region screenshot")
    observations["stroke"](page, cli, prefix)
    cli(*prefix, "scroll", "250,145", "right", "1")
    page.wait_for_function("document.querySelector('aside').scrollLeft > 0")
    gestures = [
        dict(op="hover", target="Actions"),
        dict(op="click", target="Print receipt"),
        dict(op="scroll", target=[250, 145], direction="down"),
        {"op": "drag", "from": [90, 40], "to": [290, 40]},
        dict(op="wait", text="Dispatched 271"),
        dict(op="read", what="text"),
    ]
    assert "Printed" in cli(*prefix, "run", json.dumps(gestures))
    assert page.locator("#done > #ticket").count() == 1
    assert page.locator("aside").evaluate("e => e.scrollTop > 0")
    check_active("signature, scrolling, hover menu and HTML drop")
    pickers = "[typeof showOpenFilePicker, typeof showSaveFilePicker]"
    native = ["function", "function"]
    assert owner.evaluate(pickers) == native
    cli("tab", "new", url + "/invoice", "--foreground", "--prefer-downloads", failure="background tab")
    with ctx.expect_page() as opened:
        cli("js", f'computer.newTab("{url}/invoice", {{preferDownloads:true}})')
    export = opened.value
    assert export.evaluate(pickers) == ["undefined", "undefined"]
    assert owner.evaluate(pickers) == page.evaluate(pickers) == native
    export.reload()
    assert export.evaluate(pickers) == native
    export.close()
    check_active("download mode and reload")
    if args.agent_out:
        cli(*prefix, "reload")
    cli("end")
    if args.agent_out:
        assert page.locator("#done > #ticket").count() == 0
        assert not page.locator("output").text_content()
        exercise_agent(tab, page, args.agent_out, owner_state)
        check_active("agent")
        assert draft.input_value() == "Keep my draft"

    # Intentionally select a running tab only after measuring background work.
    page.goto(url + "/invoice")
    cli(*prefix, "state")
    exercise_takeover(
        page, prefix, page.get_by_label("Memo", exact=True), wrong, "activation",
        activate=lambda: worker.evaluate("id => chrome.tabs.update(id, {active:true})", tab),
    )
    assert worker.evaluate(active) == tab
    cli(*prefix, "state")
    cli(*prefix, "run", json.dumps([dict(op="fill", target="Memo", value="resumed")]))
    assert page.get_by_label("Memo", exact=True).input_value() == "resumed"
    cli("end")


def exercise_first_window(ctx, url):
    """An inactive tab alone doesn't prevent Chrome from focusing a new window."""
    worker = ctx.service_workers[0] if ctx.service_workers else ctx.wait_for_event("serviceworker")
    owner = ctx.pages[0]
    owner.goto(url + "/login")
    worker.evaluate("""async () => {
        const [tab] = await chrome.tabs.query({active: true});
        const popup = await chrome.windows.create({tabId: tab.id, type: "popup", focused: true});
        globalThis.focusChanges = [];
        chrome.windows.onFocusChanged.addListener(id => {
            if (id !== popup.id) focusChanges.push(id);
        });
    }""")
    windows = "chrome.windows.getAll().then(ws => ws.map(w => [w.type, w.focused]))"
    assert worker.evaluate(windows) == [["popup", True]]
    owner.get_by_label("Draft").fill("owner draft")
    for _ in range(50):
        if owner.url in subprocess.run([CLI, "tabs"], capture_output=True, text=True, timeout=5).stdout:
            break
        time.sleep(0.05)
    else:
        raise RuntimeError("Popup profile did not connect")
    urls = [url + "/invoice#" + lane for lane in ("first", "second")]
    cli("parallel", json.dumps([dict(url=u, read="text", close=False) for u in urls]))
    owner.wait_for_function("document.hasFocus()")
    assert sorted(worker.evaluate(windows)) == [["normal", False], ["popup", True]]
    assert not worker.evaluate("focusChanges")
    assert owner.get_by_label("Draft").input_value() == "owner draft"
    assert sorted(page.url for page in ctx.pages if page != owner) == urls
    cli("end")


def exercise_profiles(launch, extension_id, url):
    def identify(ctx, marker, rename):
        owner = ctx.pages[0]
        owner.goto(url + "/login#" + marker)
        popup = ctx.new_page()
        popup.goto(f"chrome-extension://{extension_id}/profile.html")
        field = popup.get_by_label("Profile name")
        if rename:
            field.fill("Work")
            popup.get_by_role("button", name="Save").click()
            popup.get_by_text("Saved", exact=True).wait_for()
        else:
            assert field.input_value() == "Work"
        popup.close()
        for _ in range(50):
            result = subprocess.run(
                [CLI, "browsers"], capture_output=True, text=True, timeout=5
            )
            for line in result.stdout.splitlines():
                if " — Work  " not in line:
                    continue
                key = line.split("  ")[0]
                tabs = cli("tabs", "--profile", key)
                if owner.url in tabs:
                    assert tabs.count(url + "/login#") == 1
                    return key
            time.sleep(0.05)
        raise RuntimeError("Profile label or account routing did not update")

    with launch("work") as first, launch("personal") as second:
        a = identify(first, "one", True)
        b = identify(second, "two", True)
        assert a != b
        for selector in [None, "Work", "Chrome", a[:-1], "retired"]:
            cli("js", f"cua.getBrowser({json.dumps(selector)})", failure="Choose one connected profile")
        for key in (a, b):
            assert key in cli("js", f"console.log(cua.getBrowser({json.dumps(key)}).browserId)")
        for flags in ([], ["--profile", "Work"], ["--profile", a[:-1]]):
            cli(
                "tab",
                "new",
                url + "/login",
                *flags,
                failure="Choose one connected profile",
            )
        assert len(first.pages) == len(second.pages) == 1
        # The same title, URL and profile label must still address different
        # unsaved forms. Opening the URL again would discard the draft.
        for ctx, key in [(first, a), (second, b)]:
            with ctx.expect_page():
                cli("tab", "new", url + "/invoice", "--profile", key)
        cli(
            "js",
            f"""const invoices = [{json.dumps(a)}, {json.dumps(b)}].map(key => {{
                const row = computer.tabs(key).find(t => t.url === {json.dumps(url + "/invoice")});
                return cua.getTab(row, {{emit:false}});
            }});
            for (const i of [0, 1, 0]) {{
                invoices[i].run([{{op:"fill",target:"Memo",value:"private-"+i}}], {{emit:false}});
            }}""",
        )
        cli(
            "js",
            "computer.run({profile:'retired',close:true,steps:[]})",
            failure="Choose one connected profile",
        )
        for i, ctx in enumerate([first, second]):
            assert len(ctx.pages) == 2
            assert ctx.pages[1].get_by_label("Memo").input_value() == f"private-{i}"
            assert ctx.pages[0].evaluate("document.visibilityState") == "visible"
            with ctx.pages[1].expect_event("close"):
                cli("js", f"invoices[{i}].close()")
            assert len(ctx.pages) == 1
        cli("end")
    with launch("personal") as restarted:
        assert identify(restarted, "two", False) == b
        cli(
            "tab",
            "new",
            url + "/login",
            "--profile",
            a,
            failure="Choose one connected profile",
        )
        assert len(restarted.pages) == 1
        cli("end")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--installed-chrome", action="store_true",
        help="Use installed Google Chrome headlessly with temporary profiles.",
    )
    parser.add_argument(
        "--agent-out",
        type=Path,
        help="Run a real MCP trial, keeping private traces in a new directory.",
    )
    parser.add_argument("--public", action="store_true", help="Visit Python docs, Wikipedia and TodoMVC.")
    dispatch = parser.add_mutually_exclusive_group()
    dispatch.add_argument("--dispatch-out", type=Path, help="Preview PDF to Chrome. Quit Preview first.")
    dispatch.add_argument("--manifest-out", type=Path, help="Preview to TextEdit to Chrome. Use a free Mac.")
    parser.add_argument(
        "--concurrent-out",
        type=Path,
        help="Run three live model sessions with simulated owner input in a fresh profile.",
    )
    parser.add_argument(
        "--download-only",
        action="store_true",
        help="Exercise Excalidraw's download path without Chrome's native save picker.",
    )
    parser.add_argument("--hard", action="store_true", help="Add a fourth session and a larger diagram.")
    parser.add_argument("--samples", type=int, default=0, help="Additional timed MCP board reads.")
    parser.add_argument("--endurance", type=int, help="Seconds with three concurrent MCP clients.")
    args = parser.parse_args()
    if (args.download_only or args.hard) and not args.concurrent_out:
        parser.error("--download-only and --hard require --concurrent-out")
    os.environ["T3CODE_THREAD_ID"] = f"front-desk-browser-{uuid.uuid4()}"
    key = base64.b64decode(json.loads((EXT / "manifest.json").read_text())["key"])
    extension_id = "".join(
        chr(97 + int(c, 16)) for c in hashlib.sha256(key).hexdigest()[:32]
    )
    name = "com.usealmanac.frontdesk.browser"
    with (
        ThreadingHTTPServer(("127.0.0.1", 0), Site) as server,
        tempfile.TemporaryDirectory() as tmp,
        sync_playwright() as pw,
    ):
        server.receipts = []
        server.parts = []
        folder = Path(tmp)

        def launch(profile):
            home = folder / profile
            host = home / "NativeMessagingHosts" / (name + ".json")
            host.parent.mkdir(parents=True, exist_ok=True)
            host.write_text(
                json.dumps(
                    dict(
                        name=name,
                        description="Front Desk test",
                        type="stdio",
                        path=str(HELPERS / "front-desk-browser-bridge"),
                        allowed_origins=[f"chrome-extension://{extension_id}/"],
                    )
                )
            )
            flags = [f"--disable-extensions-except={EXT}", f"--load-extension={EXT}"]
            if args.installed_chrome:
                # Stable ignores --load-extension. Use the private Playwright
                # pipe on this disposable profile, never a user's running browser.
                flags = ["--enable-unsafe-extension-debugging", "--disable-background-networking"]
            ctx = pw.chromium.launch_persistent_context(
                str(home),
                channel="chrome" if args.installed_chrome else "chromium",
                ignore_default_args=["--disable-extensions"] if args.installed_chrome else None,
                headless=True,
                args=flags,
            )
            if args.installed_chrome:
                session = ctx.browser.new_browser_cdp_session()
                try:
                    print(session.send("Browser.getVersion")["product"])
                    loaded = session.send("Extensions.loadUnpacked", {"path": str(EXT)})
                    assert loaded["id"] == extension_id
                finally:
                    session.detach()
            ctx.set_default_timeout(5000)
            return ctx

        threading.Thread(target=server.serve_forever, daemon=True).start()
        url = f"http://127.0.0.1:{server.server_port}"
        try:
            if args.endurance:
                with launch("endurance") as ctx:
                    runpy.run_path(str(Path(__file__).with_name("endurance.py")))["exercise"](ctx, url, CLI, cli, args.endurance)
            if args.concurrent_out:
                trial = runpy.run_path(str(Path(__file__).with_name("multitask.py")))
                with launch("concurrent") as ctx:
                    trial["exercise"](ctx, url, CLI, cli, args.concurrent_out, hard=args.hard, prefer_downloads=args.download_only)
            with launch("primary") as ctx:
                exercise(ctx, folder, url, args)
                digest = hashlib.sha256(INVOICE.replace(b"42", b"57")).hexdigest()
                assert server.receipts == [digest, digest]
                data = INVOICE.replace(b"42", b"57")
                assert server.parts == [
                    (path, f"bytes {i}-{i}/{len(data)}", data[i:i+1])
                    for path in ("/parts", "/gap", "/resume")
                    for i in (range(len(data)) if path == "/resume" else reversed(range(len(data))))
                    if path != "/gap" or i != 2
                ]
            with launch("popup") as ctx:
                exercise_first_window(ctx, url)
            exercise_profiles(launch, extension_id, url)
        finally:
            server.shutdown()
            cli("js", "--reset")
    print("Passed")


if __name__ == "__main__":
    main()
