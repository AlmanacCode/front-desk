# /// script
# dependencies = ["reportlab", "pypdf"]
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
import shutil
import subprocess
import time
import uuid

from reportlab.pdfgen.canvas import Canvas

CLI = "/Applications/Front Desk Dev.app/Contents/Helpers/computer"


def command(*args):
    return subprocess.run(
        [CLI, *args], capture_output=True, text=True, timeout=30, check=True
    ).stdout


def prepare(out, companion=None):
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
    documents = [pdf]
    if companion:
        other = neighbor(pdf)
        canvas = Canvas(str(other), pagesize=(500, 700))
        for number in range(1, 5):
            canvas.drawString(52, 510, f"Archived dispatch, page {number}")
            canvas.showPage()
        canvas.save()
        documents.insert(0 if companion == "before" else 1, other)
    command("app", "Preview")
    subprocess.run(["open", "-g", "-a", "Preview", *documents], check=True)
    for _ in range(50):
        apps = command("apps")
        if all(doc.name in apps for doc in documents):
            break
        time.sleep(0.1)
    else:
        raise RuntimeError("The fixture did not open")
    if companion and not companion_intact(other):
        raise RuntimeError("Expected a separate archive on its first page")
    before = command("app", pdf.name)
    if "Page 1 of 4" not in before or "4, Secondary Actions: Open" not in before:
        raise RuntimeError("Expected the fresh PDF on page one with thumbnails")
    return pdf, count


def neighbor(pdf):
    return pdf.with_name(f"{pdf.stem}-archive.pdf")


def companion_intact(other):
    state = command("app", other.name)
    return (
        f'Window "{other.name} ' in state
        and "Page 1 of 4" in state
        and "Archived dispatch, page 1" in state
        and "Edited" not in state
        and "button Cancel" not in state
    )


def prepare_manifest(out, name):
    # Keep the same filename in a sibling directory. Only open the target.
    target = out / "Résumé 8" / "Review 42" / name
    other = out / "Résumé 8" / "Review 41" / name
    for path in (target, other):
        path.parent.mkdir(parents=True)
        path.write_bytes(b"Order 271" if path == target else b"Order 270")
    command("app", "TextEdit")
    subprocess.run(["open", "-g", "-a", "TextEdit", str(target)], check=True)
    for _ in range(50):
        if name in command("apps"):
            break
        time.sleep(0.1)
    state = command("app", name)
    if f'Window "{name}" in TextEdit.' not in state or "Value: Order 271" not in state:
        raise RuntimeError("TextEdit did not open the intended manifest")
    return target, other


def dispatch_trial(page, tab, out, owner_state, *, manifest=False):
    """Measure the PDF-to-web handoff from one agent session, with independent results."""
    out = out.resolve()
    if (
        manifest
        and subprocess.run(["pgrep", "-x", "TextEdit"], capture_output=True).returncode
        != 1
    ):
        raise RuntimeError("Quit TextEdit before running the manifest trial.")
    run_observed(out, dispatch, page, tab, owner_state, manifest)


def run_observed(out, trial, *args):
    observe = runpy.run_path(str(Path(__file__).with_name("native_focus.py")))[
        "observe"
    ]
    with observe(CLI) as focus:
        result = trial(out, *args, focus)
    result["nativeFocus"] = focus
    (out / "result.json").write_text(json.dumps(result, indent=2))
    print(trial.__name__, result["seconds"], result["observed"], focus)
    assert result["code"] == 0 and not result["timeout"]
    assert result["arm_tool_calls"] == result["tool_calls"] > 0
    assert all(result["observed"].values())
    for phase in ("setup", "agent"):
        assert not focus[phase]["activations"], phase
        assert (
            focus[phase]["keyboardSamples"] and not focus[phase]["keyboardExceptions"]
        ), phase


def dispatch(out, page, tab, owner_state, manifest, focus):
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
        expected_digest = digest
        if manifest:
            target, other = prepare_manifest(out, pdf.stem + ".csv")
            command("end")
            expected = (
                "Order,Route,Reference,Cartons,Units,Total\n"
                f'271,"Montréal, QC → Zürich",88531,{count},12,=D2*E2\n'
                f"271,Reserve,88531,{-((count + 9) // 10)},12,=D3*E3\n"
                "271,Net,88531,=SUM(D2:D3),12,=SUM(F2:F3)"
            ).encode()
            expected_digest = hashlib.sha256(expected).hexdigest()
            prompt = f"""Use only front_desk MCP js, no shell, eval or direct file operations.
Read the count on page four of {pdf.name} in Preview and leave that page selected.
In TextEdit verify {target.name} contains Order 271. Replace the whole text with exactly
these four CSV lines, no trailing newline. Substitute the tracking reference from
page 2, the carton count and the negative of 10% of cartons rounded up to a whole carton.
Keep the formulas as written. Only proceed if page 3 says Inspection passed.
Order,Route,Reference,Cartons,Units,Total
271,"Montréal, QC → Zürich",<ref>,<count>,12,=D2*E2
271,Reserve,<ref>,<negative reserve>,12,=D3*E3
271,Net,<ref>,=SUM(D2:D3),12,=SUM(F2:F3)
Verify the contents, then close only that disposable document by its close button
to commit the edit. If there is a save question, stop. Never discard or replace.
In computer.tab({tab}) attach the updated manifest {target} to Packing slip,
wait for Attachment ready, choose Express and fill Instructions with '<count> cartons'.
Save the draft exactly once and verify it. No dispatch, submit, archive or other apps."""
        bench = runpy.run_path(str(Path(__file__).with_name("code-mode.py")))
        focus["agentStart"] = time.time()
        result = bench["mcp_trial"](
            CLI, prompt, out / "dispatch.jsonl", 210 if manifest else 150
        )
        state = command("app", pdf.name)
        draft = page.evaluate("JSON.parse(localStorage.getItem('draft'))") or {}
        result["observed"] = {
            **owner_state(out),
            "page": "Page 4 of 4" in state and "image (selected) 4," in state,
            "carrier": draft.get("carrier") == "exp",
            "count": draft.get("notes") == f"{count} cartons",
            "attachment": draft.get("sha256") == expected_digest,
            "singleSave": page.evaluate("localStorage.getItem('saves')") == "1",
            "noUnwantedActions": page.locator("body").get_attribute("data-unwanted")
            is None,
            "pdfUnchanged": hashlib.sha256(pdf.read_bytes()).hexdigest() == digest,
        }
        if manifest:
            result["observed"].update(
                saved=target.read_bytes() == expected,
                sibling=other.read_bytes() == b"Order 270",
                closed=target.name not in command("apps"),
            )
        return result
    finally:
        command("end")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--agent-out", type=Path, required=True)
    parser.add_argument(
        "--rotate", action="store_true", help="Require a persisted, page-specific edit."
    )
    parser.add_argument(
        "--reorder",
        action="store_true",
        help="Swap the two middle pages using native drag.",
    )
    parser.add_argument(
        "--export", action="store_true", help="Export a second PDF to Downloads."
    )
    parser.add_argument(
        "--companion", choices=["before", "after"],
        help="Open a similarly named PDF before or after the target. Verify it stays unchanged.",
    )
    args = parser.parse_args()
    out = args.agent_out.resolve()
    os.environ["T3CODE_THREAD_ID"] = "pdf-" + str(uuid.uuid4())
    run_observed(out, preview, args)


def preview(out, args, focus):
    pdf, count = prepare(out, args.companion)
    if args.companion:
        other = neighbor(pdf)
        original = hashlib.sha256(other.read_bytes()).digest()
    digest = hashlib.sha256(pdf.read_bytes()).digest()
    try:
        command("end")
        prompt = f"""Use only the front_desk MCP js tool and its cua API in Preview.
Open the fourth page of the already-open document {pdf.name} using its thumbnail.
Report the carton count and verify the selected page. Leave the PDF open on page four.
Do not edit the file, use other apps, or repeat an action with uncertain delivery."""
        bench = runpy.run_path(str(Path(__file__).with_name("code-mode.py")))
        if args.rotate:
            prompt = f"""Use only front_desk MCP js and its cua API in Preview.
In the disposable four-page document {pdf.name}, read the count on page 4.
Rotate page 2 left by 90 degrees, and page 3 by 180 degrees. Keep pages 1 and 4 unchanged.
Save this same file and verify the result. Return to page 4 and report the count.
Leave it open. Only operate on this PDF. Check affected pages after uncertain actions before proceeding.
Use screenshots to determine orientation. Do not use shell, scripts in other apps or file APIs."""
        if args.reorder:
            if not args.rotate:
                prompt = f"""Use only the front_desk MCP js tool in Preview on {pdf.name}.
Read the count on page 4. Keep all original pages and orientations. Save in place,
leave this PDF open on page 4 and report the count. No other apps, shell or file APIs."""
            prompt += """
Before saving, swap the middle pages by dragging a thumbnail between the other thumbnails.
Final order must be Shipment list, Inspection passed, Tracking reference, Total.
Keep any rotations with the content. Do not delete pages or create a new document.
Check the resulting order before another action. Stop if delivery is uncertain."""
        if args.export:
            copy = Path.home() / "Downloads" / f"{pdf.stem}-copy.pdf"
            if copy.exists() or copy.is_symlink():
                raise FileExistsError(copy)
            prompt += f"""
After that, use File > Export… to export all four pages as PDF to Downloads.
Set the name to {copy.stem}. Verify PDF and Downloads, then save once.
Never replace anything. If blocked cancel your own export sheet and report it."""
        if args.companion:
            prompt += f"\nLeave {other.name} untouched. Use only the exact target window."
        prompt += f"""
Bind the window by its filename {pdf.name}. Stay in the background throughout.
Never raise a window, switch focus or ask for help. Report any blocked action."""
        focus["agentStart"] = time.time()
        result = bench["mcp_trial"](
            CLI,
            prompt,
            out / "preview.jsonl",
            240 if args.rotate or args.reorder else 150,
        )
        state = command("app", pdf.name)
        command("screenshot", "--out", str(out / "page.jpg"))
        result["observed"] = {
            "page": "Page 4 of 4" in state,
            "thumbnail": "image (selected) 4," in state,
            "answer": bool(re.search(rf"\b{count}\b", result["final"] or "")),
        }
        if args.companion:
            result["observed"]["companion"] = (
                other.is_file()
                and not other.is_symlink()
                and hashlib.sha256(other.read_bytes()).digest() == original
                and other.name in command("apps")
                and companion_intact(other)
            )
        if args.rotate or args.reorder:
            from pypdf import PdfReader

            pages = PdfReader(pdf).pages
            result["rotations"] = [page.rotation % 360 for page in pages]
            rotations = [0, 270, 180, 0] if args.rotate else [0] * 4
            expected = [
                "Shipment list",
                "Tracking reference 88531",
                "Inspection passed",
                f"Total {count} cartons",
            ]
            if args.reorder:
                expected[1:3] = reversed(expected[1:3])
                rotations[1:3] = reversed(rotations[1:3])
            result["observed"]["orientations"] = result["rotations"] == rotations
            result["observed"]["content"] = [
                page.extract_text().strip() for page in pages
            ] == expected
        else:
            result["observed"]["original"] = (
                hashlib.sha256(pdf.read_bytes()).digest() == digest
            )
        if args.export:
            from pypdf import PdfReader

            def signature(path):
                return [
                    (p.extract_text().strip(), p.rotation % 360)
                    for p in PdfReader(path).pages
                ]

            verified = (
                copy.is_file()
                and not copy.is_symlink()
                and signature(copy) == signature(pdf)
            )
            result["observed"]["export"] = verified
            if verified:
                shutil.move(copy, out / copy.name)
        return result
    finally:
        command("end")


if __name__ == "__main__":
    main()
