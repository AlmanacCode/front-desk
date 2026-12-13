# /// script
# dependencies = ["playwright"]
# ///
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors
"""Exercise the real Dev bridge with a temporary Chrome profile and cookie-gated site."""

import base64
import hashlib
import json
import os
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


def exercise(ctx, folder, url):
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
      chrome.tabs.onActivated.addListener(({tabId}) => activations.push(tabId));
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
    box = page.get_by_label("Reviewed")
    for op in ("check", "check", "uncheck"):
        cli(*prefix, "run", json.dumps([dict(op=op, target="Reviewed")]))
        check_active(op)
        assert box.is_checked() == (op == "check")
    with page.expect_download() as download:
        cli(*prefix, "run", json.dumps([dict(op="click", target="Download invoice")]))
    check_active("download")
    receipt = folder / "receipt.txt"
    download.value.save_as(receipt)
    assert receipt.read_bytes() == INVOICE
    cli(
        *prefix,
        "run",
        json.dumps([dict(op="upload", target="Receipt", files=[str(receipt)])]),
    )
    page.get_by_text(INVOICE.decode(), exact=True).wait_for()
    check_active("upload")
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
    pause = [
        dict(op="fill", target="Memo", value="before"),
        dict(op="wait", text="continue-now"),
        wrong,
    ]
    with subprocess.Popen(
        [CLI, *prefix, "run", json.dumps(pause)], stderr=subprocess.PIPE, text=True
    ) as proc:
        page.wait_for_function(
            'document.querySelector("input[type=text]").value==="before"'
        )
        field.click()
        page.keyboard.type("PERSON")
        page.evaluate(
            'document.body.insertAdjacentHTML("beforeend","<p>continue-now</p>")'
        )
        _, error = proc.communicate(timeout=10)
        assert proc.returncode and "user_acting" in error, error
        assert field.input_value() == "beforePERSON"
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
        for flags in ([], ["--profile", "Work"], ["--profile", a[:-1]]):
            cli(
                "tab",
                "new",
                url + "/login",
                *flags,
                failure="Choose one connected profile",
            )
        assert len(first.pages) == len(second.pages) == 1
        for ctx, other, key in [(first, second, a), (second, first, b)]:
            with ctx.expect_page():
                cli("tab", "new", url + "/login", "--profile", key)
            assert len(other.pages) == 1
            cli("tab", "close")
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
            ctx = pw.chromium.launch_persistent_context(
                str(home),
                channel="chromium",
                headless=True,
                args=[f"--disable-extensions-except={EXT}", f"--load-extension={EXT}"],
            )
            ctx.set_default_timeout(5000)
            return ctx

        threading.Thread(target=server.serve_forever, daemon=True).start()
        url = f"http://127.0.0.1:{server.server_port}"
        try:
            with launch("primary") as ctx:
                exercise(ctx, folder, url)
            exercise_profiles(launch, extension_id, url)
        finally:
            server.shutdown()
    print("Passed")


if __name__ == "__main__":
    main()
