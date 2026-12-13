#!/usr/bin/env python3
# SPDX-License-Identifier: MIT
# Copyright (c) 2026 Front Desk contributors

"""Run the Mac UI benchmark serially, with independent checks outside the timer."""

import argparse
import itertools
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import tempfile
import time
import uuid

ROOT = Path(__file__).resolve().parents[2]
T3_CODEX = (
    Path.home() / ".t3/codex-cli-0.170.0/node_modules/@openai/codex-darwin-arm64"
    / "vendor/aarch64-apple-darwin/bin/codex"
)
ARMS = {
    "codex-native": "Use only Codex’s built-in computer-use tool (cua_repl).",
    "codex-cli": "Use only the Front Desk computer CLI through your shell tool. Follow the skill below.",
    "codex-mcp": "Use only the front_desk MCP js tool. Use its cua API for all app interactions.",
    "claude-cli": "Use only the Front Desk computer CLI through Bash. Follow the skill below.",
}
TASKS = ("calculator", "note", "multi-app")
NOTE = "Trip checklist\nPack the charger\nPrint the tickets\nCall the hotel"
SEED = "83"
CLI_ARM = {"codex-cli", "claude-cli"}
DISPLAY = re.compile(r"Value: ([^,\n]+), Description: main display\b", re.IGNORECASE)
ENV = {
    key: value for key, value in os.environ.items()
    if key not in {"CODEX_THREAD_ID", "T3CODE_THREAD_ID", "CLAUDE_CODE_SESSION_ID", "COMPUTER_SESSION", "CLAUDECODE"}
}


def agent_command(args, arm, cwd):
    if arm == "claude-cli":
        command = [
            args.claude, "-p", "--verbose", "--output-format", "stream-json", "--setting-sources", "",
            "--strict-mcp-config", "--tools", "Bash", "--allowedTools", "Bash(computer)", "Bash(computer *)",
            "--permission-mode", "dontAsk",
        ]
        return command + (["--model", args.claude_model] if args.claude_model else [])
    command = [
        str(args.codex), "exec", "--json", "--ephemeral", "--ignore-user-config", "--ignore-rules",
        "--skip-git-repo-check", "-C", str(cwd),
        "--disable", "browser_use", "--disable", "plugins",
        "--enable" if arm == "codex-native" else "--disable", "computer_use",
    ]
    if args.codex_model:
        command += ["--model", args.codex_model]
    if arm == "codex-native":
        for setting in args.native_config:
            command += ["-c", setting]
    if arm == "codex-cli":
        # The CLI arm needs the local Front Desk socket. It runs in the benchmark's empty cwd.
        command += ["--sandbox", "danger-full-access"]
    if arm == "codex-mcp":
        # Noninteractive exec cannot answer approval prompts. Keep review scoped to this run.
        command += ["--approve-for-me"]
        command += [
            "-c", f"mcp_servers.front_desk.command={json.dumps(args.computer, ensure_ascii=False)}",
            "-c", 'mcp_servers.front_desk.args=["mcp"]',
            "-c", "mcp_servers.front_desk.required=true",
        ]
    return command


def claude_trial(executable, text, trace, timeout_seconds, model):
    # An ephemeral Claude run still exports a named session to MCP. Give it a
    # private ID so cleanup cannot clear another client's persistent variables.
    session = str(uuid.uuid4())
    config = {"mcpServers": {"front_desk": {"command": executable, "args": ["mcp"]}}}
    tool = "mcp__front_desk__js"
    command = [
        "claude",
        "-p",
        "--model",
        model,
        "--session-id",
        session,
        "--no-session-persistence",
        "--setting-sources",
        "",
        "--strict-mcp-config",
        "--mcp-config",
        json.dumps(config),
        "--tools",
        "",
        "--allowedTools",
        tool,
        "--permission-mode",
        "dontAsk",
        "--disable-slash-commands",
        "--output-format",
        "stream-json",
        "--verbose",
    ]
    try:
        with tempfile.TemporaryDirectory() as cwd:
            code, timeout, seconds = run_agent(
                command, text, cwd, trace, timeout_seconds, ENV
            )
    finally:
        subprocess.run(
            [executable, "js", "--reset"],
            env={**ENV, "CLAUDE_CODE_SESSION_ID": session},
            stdout=subprocess.DEVNULL,
            timeout=10,
            check=True,
        )
    calls = {}
    result = {}
    for event in events(trace):
        if event.get("type") == "assistant":
            for block in event["message"]["content"]:
                if block["type"] == "tool_use":
                    calls[block["id"]] = block["name"]
        elif event.get("type") == "result":
            result = event
    usage = result.get("usage", {})
    return dict(
        seconds=seconds,
        code=code or int(not result or result.get("is_error", False)),
        timeout=timeout,
        tool_calls=len(calls),
        arm_tool_calls=list(calls.values()).count(tool),
        model=list(result.get("modelUsage", {})) or [model],
        final=result.get("result"),
        tokens={k: v for k, v in usage.items() if k.endswith("_tokens")},
    )


def mcp_trial(executable, text, trace, timeout_seconds=150):
    if model := ENV.get("FRONT_DESK_CLAUDE_MODEL"):
        return claude_trial(str(executable), text, trace, timeout_seconds, model)
    args = argparse.Namespace(computer=executable, codex="codex", codex_model=None)
    with tempfile.TemporaryDirectory() as cwd:
        code, timeout, seconds = run_agent(
            agent_command(args, "codex-mcp", cwd), text, cwd, trace, timeout_seconds, ENV,
        )
    return dict(seconds=seconds, code=code, timeout=timeout,
                **measure(events(trace), "codex-mcp", executable))


def prompt(arm, task, note_file, skill, executable):
    if task == "calculator":
        work = "In Calculator, clear the current calculation, enter 7 × 6, and verify the result in the display."
    else:
        if task == "note":
            work = f"Create a new TextEdit document and enter exactly these four lines:\n\n{NOTE}\n"
        else:
            work = (
                "Read the value already displayed in Calculator. Create a new TextEdit document "
                "containing exactly that value. Leave the Calculator value as it was."
            )
        work += (
            f"\nUsing the TextEdit UI, save the new document as plain text at {json.dumps(str(note_file))} "
            "and verify the document content. Do not approximate the filename."
        )
    binary = ""
    if arm == "codex-cli":
        # A login shell can reset PATH to the installed release during a Dev run.
        binary = f" Always invoke {json.dumps(executable)} by its quoted absolute path in place of computer."
    return (
        f"{ARMS[arm]}{binary} Do not use another automation tool, AppleScript, or direct file writes.\n\n"
        f"{work}\nIn your final reply report the result you saw.\n"
        + (f"\nFront Desk skill\n\n{skill}" if arm in CLI_ARM else "")
    )


def run_agent(command, text, cwd, output, timeout, env):
    with output.open("w") as stdout, output.with_suffix(".stderr").open("w") as stderr:
        start = time.monotonic()
        run = subprocess.Popen(
            command, stdin=subprocess.PIPE, stdout=stdout, stderr=stderr,
            cwd=cwd, env=env, text=True, start_new_session=True,
        )
        try:
            run.communicate(text, timeout=timeout)
            timed_out = False
        except (subprocess.TimeoutExpired, KeyboardInterrupt) as error:
            try:
                os.killpg(run.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            run.communicate()
            if isinstance(error, KeyboardInterrupt):
                raise
            timed_out = True
        return run.returncode, timed_out, round(time.monotonic() - start, 3)


def events(path):
    for line in path.read_text(encoding="utf-8").splitlines():
        try:
            yield json.loads(line)
        except json.JSONDecodeError:
            # A timeout can cut off the last event. Keep everything recorded before it.
            continue


def measure(events, arm, executable):
    calls = {}
    usage = None
    final = None
    for event in events:
        kind = event.get("type")
        if arm == "claude-cli":
            if kind == "assistant":
                for block in event.get("message", {}).get("content", []):
                    if block.get("type") == "tool_use":
                        calls[block["id"]] = block["name"] + " " + json.dumps(block.get("input", {}))
            if kind == "result":
                usage = event.get("usage")
                final = event.get("result")
        else:
            if kind in {"item.started", "item.completed"}:
                item = event.get("item", {})
                if item.get("type") in {
                    "command_execution", "mcp_tool_call", "dynamic_tool_call", "web_search", "file_change",
                }:
                    calls[item["id"]] = " ".join(
                        str(item.get(key, "")) for key in ("server", "tool", "name", "command")
                    )
                if kind == "item.completed" and item.get("type") == "agent_message":
                    final = item.get("text")
            if kind == "turn.completed":
                usage = event.get("usage")
    pattern = {
        "codex-native": r"\bcua_repl\b|mcp__cua_repl__",
        "codex-cli": re.escape(executable),
        "codex-mcp": r"\bfront_desk\b|mcp__front_desk__",
        "claude-cli": r"^Bash .*\bcomputer\b",
    }[arm]
    used = sum(bool(re.search(pattern, call)) for call in calls.values())
    tokens = None
    if usage is not None:
        cached = usage.get("cached_input_tokens", usage.get("cache_read_input_tokens", 0))
        cache_write = usage.get("cache_creation_input_tokens", 0)
        input_tokens = usage.get("input_tokens")
        if arm == "claude-cli" and input_tokens is not None:
            input_tokens += cached + cache_write
        tokens = {
            "input": input_tokens, "cached_input": cached, "output": usage.get("output_tokens"),
            "provider_usage": usage,
        }
    return {"tool_calls": len(calls), "arm_tool_calls": used, "tokens": tokens, "final": final}


def computer(executable, *arguments):
    return subprocess.run(
        [executable, *arguments], text=True, capture_output=True, env=ENV, timeout=120, check=False,
    )


def read_calculator(executable):
    # Give the prior agent's lease time to be released after its process exits.
    end = time.monotonic() + 15
    try:
        while True:
            result = computer(executable, "--json", "app", "Calculator")
            try:
                reply = json.loads(result.stdout)
            except json.JSONDecodeError:
                return None, result.stderr.strip() or "Calculator read returned no JSON"
            problem = (reply.get("problem") or reply).get("type", "")
            if result.returncode == 0:
                matched = DISPLAY.search(reply.get("output", ""))
                return (matched.group(1).strip() if matched else None), None
            if not problem.endswith("#window_in_use") or time.monotonic() >= end:
                return None, (reply.get("problem") or reply).get("detail", "Calculator read failed")
            time.sleep(1)
    finally:
        computer(executable, "end")


def seed_calculator(executable):
    code = """
const calc = computer.app("Calculator");
for (const label of [/^(all )?clear$/, /^eight$/, /^three$/, /^equals$/]) {
  const button = calc.elements().find(el => el.role === "button" && label.test(el.description.toLowerCase()));
  if (!button) throw new Error("Calculator key missing: " + label);
  calc.click(button);
}
calc.state({full: true});
"""
    try:
        result = computer(executable, "js", code)
        shown = list(DISPLAY.finditer(result.stdout))
        if result.returncode or not shown or shown[-1].group(1).strip() != SEED:
            raise RuntimeError(f"Calculator seed failed: {result.stderr or result.stdout}")
    finally:
        computer(executable, "end")


def verify(executable, task, note):
    if task == "calculator":
        observed, error = read_calculator(executable)
        return observed == "42", observed, error
    try:
        observed = note.read_text(encoding="utf-8-sig").removesuffix("\n")
    except (OSError, UnicodeError) as error:
        return False, None, str(error)
    if task == "note":
        return observed == NOTE, observed, None
    display, error = read_calculator(executable)
    return observed == SEED and display == SEED, {"note": observed, "calculator": display}, error


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, required=True, help="New directory for traces and results.jsonl.")
    parser.add_argument("--live", action="store_true", help="Confirm that the Mac is free for real UI input.")
    parser.add_argument("--arm", choices=ARMS, action="append", help="Repeat to choose arms. Default: all four.")
    parser.add_argument("--task", choices=TASKS, action="append", help="Repeat to choose tasks. Default: all three.")
    parser.add_argument("--repeats", type=int, default=1)
    parser.add_argument("--timeout", type=int, default=180, help="Seconds per agent run.")
    parser.add_argument("--codex", type=Path, default=shutil.which("codex") or T3_CODEX)
    parser.add_argument("--claude", default="claude")
    parser.add_argument("--computer", default=shutil.which("computer") or str(Path.home() / ".local/bin/computer"))
    parser.add_argument("--codex-model")
    parser.add_argument("--claude-model")
    parser.add_argument(
        "--native-config", action="append", default=[], metavar="KEY=VALUE",
        help="Extra Codex config for the built-in arm only, if this installation needs it.",
    )
    args = parser.parse_args()
    if not args.live:
        parser.error("Use --live only when the Mac is free for UI input.")
    if args.repeats < 1 or args.timeout < 1:
        parser.error("--repeats and --timeout must be positive.")
    arms = list(dict.fromkeys(args.arm or ARMS))
    tasks = list(dict.fromkeys(args.task or TASKS))
    computer_path = shutil.which(args.computer)
    if not computer_path:
        parser.error("Pass the installed Front Desk command with --computer.")
    args.computer = os.path.abspath(computer_path)
    env = ENV.copy()
    # Keep the installed command's filename and symlink intact for shell discovery and app lookup.
    env["PATH"] = os.path.dirname(args.computer) + os.pathsep + env.get("PATH", "")
    args.codex = args.codex.expanduser().absolute()
    if any(arm != "claude-cli" for arm in arms) and not os.access(args.codex, os.X_OK):
        parser.error(f"Codex executable unavailable: {args.codex}")
    if "claude-cli" in arms:
        claude_path = shutil.which(args.claude)
        if not claude_path:
            parser.error(f"Claude executable unavailable: {args.claude}")
        args.claude = os.path.abspath(claude_path)
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=False)
    skill = (ROOT / "resources/skill/SKILL.md").read_text(encoding="utf-8")
    failed = False
    with tempfile.TemporaryDirectory(prefix="front-desk-bench-") as cwd, (out / "results.jsonl").open("w") as results:
        for task, run in itertools.product(tasks, range(1, args.repeats + 1)):
            # Rotate order across repeats to spread out warm starts.
            offset = (run - 1) % len(arms)
            for arm in arms[offset:] + arms[:offset]:
                label = f"{task}.{run}.{arm}"
                note = out / f"{label}.txt"
                trace = out / f"{label}.jsonl"
                prep_error = None
                if task in {"calculator", "multi-app"}:
                    try:
                        seed_calculator(args.computer)
                    except (RuntimeError, subprocess.TimeoutExpired) as error:
                        prep_error = str(error)
                if prep_error is None:
                    code, timeout, seconds = run_agent(
                        agent_command(args, arm, cwd), prompt(arm, task, note, skill, args.computer), cwd, trace, args.timeout, env,
                    )
                    metrics = measure(events(trace), arm, args.computer)
                    try:
                        verified, observed, error = verify(args.computer, task, note)
                    except subprocess.TimeoutExpired:
                        verified, observed, error = False, None, "Independent verification timed out"
                else:
                    code, timeout, seconds = None, False, None
                    metrics = {"tool_calls": 0, "arm_tool_calls": 0, "tokens": None, "final": None}
                    verified, observed, error = False, None, prep_error
                success = code == 0 and not timeout and verified and metrics["arm_tool_calls"] > 0
                row = {
                    "task": task, "arm": arm, "repeat": run, "wall_seconds": seconds, "exit_code": code,
                    "timed_out": timeout, **metrics, "success": success, "verified": verified,
                    "observed": observed, "verification_error": error,
                }
                results.write(json.dumps(row, ensure_ascii=False) + "\n")
                results.flush()
                print(f"{label}: {'success' if success else 'failed'}, {seconds}s, {metrics['tool_calls']} calls",
                      flush=True)
                failed = failed or not success
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
