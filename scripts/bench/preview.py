# /// script
# dependencies = ["reportlab"]
# ///
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors
"""Live PDF trial. Run on a free Mac with Preview quit and thumbnails enabled."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import runpy
import secrets
import subprocess
import time
import uuid

from reportlab.pdfgen.canvas import Canvas

CLI = "/Applications/Front Desk Dev.app/Contents/Helpers/computer"


def command(*args):
    return subprocess.run(
        [CLI, *args], capture_output=True, text=True, timeout=30, check=True
    ).stdout


def prepare(out):
    if subprocess.run(["pgrep", "-x", "Preview"], capture_output=True).returncode != 1:
        raise SystemExit("Quit Preview before running this trial.")
    out.mkdir(mode=0o700, parents=True, exist_ok=False)
    pdf = out / f"Dispatch-{uuid.uuid4().hex[:8]}.pdf"
    count = 100 + secrets.randbelow(900)
    canvas = Canvas(str(pdf), pagesize=(500, 700))
    for text in [
        "Shipment list",
        "Tracking reference 88531",
        "Inspection passed",
        f"Total {count} cartons",
    ]:
        canvas.setFont("Helvetica", 21)
        canvas.drawString(52, 510, text)
        canvas.showPage()
    canvas.save()
    command("app", "Preview")
    subprocess.run(["open", "-g", "-a", "Preview", str(pdf)], check=True)
    for _ in range(50):
        if pdf.name in command("apps"):
            break
        time.sleep(0.1)
    else:
        raise RuntimeError("The fixture did not open")
    before = command("app", pdf.name)
    if "Page 1 of 4" not in before or "4, Secondary Actions: Open" not in before:
        raise RuntimeError("Expected the fresh PDF on page one with thumbnails")
    return pdf, count


def dispatch_trial(page, tab, out, owner_state):
    """Measure the PDF-to-web handoff from one agent session, with independent results."""
    out = out.resolve()
    pdf, count = prepare(out)
    digest = hashlib.sha256(pdf.read_bytes()).hexdigest()
    try:
        command("end")
        prompt = f"""Use only the front_desk MCP js tool. In Preview, open the fourth thumbnail
of {pdf.name} and read the carton count. In computer.tab({tab}) fill Instructions with
the exact text '<count> cartons' using that number, choose Express for Carrier, and attach
the same PDF ({pdf}) to Packing slip. Wait for 'Attachment ready', then Save draft once.
Verify the draft. Leave both windows open. Do not submit, archive or dispatch an order.
Use only real UI operations on these two targets, no eval, scripts, shell or other apps."""
        bench = runpy.run_path(str(Path(__file__).with_name("code-mode.py")))
        result = bench["mcp_trial"](CLI, prompt, out / "dispatch.jsonl")
        state = command("app", pdf.name)
        draft = page.evaluate("JSON.parse(localStorage.getItem('draft'))") or {}
        result["observed"] = {
            **owner_state(out),
            "page": "Page 4 of 4" in state and "image (selected) 4," in state,
            "carrier": draft.get("carrier") == "exp",
            "count": draft.get("notes") == f"{count} cartons",
            "attachment": draft.get("sha256") == digest,
            "singleSave": page.evaluate("localStorage.getItem('saves')") == "1",
            "noUnwantedActions": page.locator("body").get_attribute("data-unwanted") is None,
            "pdfUnchanged": hashlib.sha256(pdf.read_bytes()).hexdigest() == digest,
        }
        (out / "result.json").write_text(json.dumps(result, indent=2))
        print("Dispatch", result["seconds"], result["observed"])
        assert result["code"] == 0 and not result["timeout"]
        assert result["arm_tool_calls"] == result["tool_calls"] > 0
        assert all(result["observed"].values())
    finally:
        command("end")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--agent-out", type=Path, required=True)
    out = parser.parse_args().agent_out.resolve()
    os.environ["T3CODE_THREAD_ID"] = "pdf-" + str(uuid.uuid4())
    pdf, count = prepare(out)
    digest = hashlib.sha256(pdf.read_bytes()).digest()
    try:
        command("end")
        prompt = f"""Use only the front_desk MCP js tool and its cua API in Preview.
Open the fourth page of the already-open document {pdf.name} using its thumbnail.
Report the carton count and verify the selected page. Leave the PDF open on page four.
Do not edit the file, use other apps, or repeat an action with uncertain delivery."""
        bench = runpy.run_path(str(Path(__file__).with_name("code-mode.py")))
        result = bench["mcp_trial"](CLI, prompt, out / "preview.jsonl")
        state = command("app", pdf.name)
        command("screenshot", "--out", str(out / "page.jpg"))
        result["observed"] = {
            "page": "Page 4 of 4" in state,
            "thumbnail": "image (selected) 4," in state,
            "answer": bool(re.search(rf"\b{count}\b", result["final"] or "")),
            "original": hashlib.sha256(pdf.read_bytes()).digest() == digest,
        }
        (out / "result.json").write_text(json.dumps(result, indent=2))
        print(result["seconds"], result["observed"])
        assert result["code"] == 0 and not result["timeout"]
        assert result["arm_tool_calls"] == result["tool_calls"] > 0
        assert all(result["observed"].values())
    finally:
        command("end")


if __name__ == "__main__":
    main()
