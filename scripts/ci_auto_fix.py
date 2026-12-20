#!/usr/bin/env python3
"""CI auto-fix: ask a model for a fix to a failed CI run, open a DRAFT PR.

Stdlib only. Never merges. Refuses to touch workflows, secrets, or paths outside
the repo. If the model is not confident or the patch is invalid, it only
notifies Telegram with the log excerpt.
"""
import json
import os
import re
import subprocess
import sys
import urllib.request

REPO = os.environ["REPO"]
RUN_ID = os.environ["RUN_ID"]
HEAD_SHA = os.environ["HEAD_SHA"]
WORKFLOW = os.environ.get("WORKFLOW_NAME", "CI")
MODEL = os.environ.get("AUTO_FIX_MODEL", "claude-sonnet-4-5")
API_KEY = os.environ.get("ANTHROPIC_API_KEY", "")
TG_TOKEN = os.environ.get("TELEGRAM_BOT_TOKEN", "")
TG_CHAT = os.environ.get("TELEGRAM_CHAT_ID", "")
RUN_URL = f"https://github.com/{REPO}/actions/runs/{RUN_ID}"
MAX_LOG = 20000
MAX_FILE = 20000
MAX_FILES = 8


def sh(*args, check=True, input_text=None):
    return subprocess.run(args, check=check, text=True, capture_output=True,
                          input=input_text).stdout


def notify(text):
    if not (TG_TOKEN and TG_CHAT):
        print("Telegram not configured; message:\n" + text)
        return
    data = json.dumps({"chat_id": TG_CHAT, "text": text[:4000],
                       "disable_web_page_preview": True}).encode()
    req = urllib.request.Request(
        f"https://api.telegram.org/bot{TG_TOKEN}/sendMessage", data=data,
        headers={"Content-Type": "application/json"})
    urllib.request.urlopen(req, timeout=30).read()


def failed_log():
    out = sh("gh", "run", "view", RUN_ID, "--repo", REPO, "--log-failed",
             check=False)
    return out[-MAX_LOG:]


def candidate_files(log):
    paths = set()
    for m in re.finditer(r"([A-Za-z0-9_./-]+\.[A-Za-z0-9]+)", log):
        p = m.group(1).lstrip("./")
        if os.path.isfile(p) and not p.startswith(".github/") and ".." not in p:
            paths.add(p)
    return sorted(paths)[:MAX_FILES]


def ask_model(log, files):
    blobs = []
    for p in files:
        with open(p, encoding="utf-8", errors="replace") as f:
            blobs.append({"path": p, "content": f.read()[:MAX_FILE]})
    prompt = (
        "A CI job failed on main. Propose the smallest fix.\n"
        "Reply with ONLY a JSON object: {\"confidence\": \"high|medium|low\", "
        "\"summary\": str, \"files\": [{\"path\": str, \"content\": str}]} where "
        "each file is the FULL new content of an existing file. Use low "
        "confidence and empty files if the fix is unclear.\n\n"
        f"FAILED LOG (tail):\n{log}\n\nFILES:\n{json.dumps(blobs)}"
    )
    body = json.dumps({"model": MODEL, "max_tokens": 8000,
                       "messages": [{"role": "user", "content": prompt}]}).encode()
    req = urllib.request.Request(
        "https://api.anthropic.com/v1/messages", data=body,
        headers={"x-api-key": API_KEY, "anthropic-version": "2023-06-01",
                 "content-type": "application/json"})
    resp = json.loads(urllib.request.urlopen(req, timeout=180).read())
    text = "".join(b.get("text", "") for b in resp.get("content", []))
    m = re.search(r"\{.*\}", text, re.S)
    return json.loads(m.group(0)) if m else {"confidence": "low", "files": []}


def safe_path(p):
    return (isinstance(p, str) and p and not p.startswith("/") and ".." not in p
            and not p.startswith(".github/") and not p.split("/")[-1].startswith(".env")
            and os.path.isfile(p))


def main():
    log = failed_log()
    files = candidate_files(log)
    fix = ask_model(log, files)
    edits = [f for f in fix.get("files", []) if safe_path(f.get("path"))]
    if fix.get("confidence") not in ("high", "medium") or not edits:
        notify(f"CI failed on main: {WORKFLOW}\nNo confident fix. Please look.\n"
               f"{RUN_URL}\n\nLog tail:\n{log[-1500:]}")
        return 0

    branch = f"hermes/auto-fix-{RUN_ID}"
    sh("git", "config", "user.name", "Coder")
    sh("git", "config", "user.email", "noreply@anthropic.com")
    sh("git", "checkout", "-b", branch)
    for f in edits:
        with open(f["path"], "w", encoding="utf-8") as fh:
            fh.write(f["content"])
    sh("git", "add", "--", *[f["path"] for f in edits])
    sh("git", "commit", "-m", f"fix(ci): {fix.get('summary', 'auto-fix')[:60]}")
    sh("git", "push", "-u", "origin", branch)
    body = (f"Proposed fix for failed run {RUN_URL}\n\n"
            f"{fix.get('summary', '')}\n\nConfidence: {fix['confidence']}. "
            "Draft only. Review before marking ready. This bot never merges.")
    pr = sh("gh", "pr", "create", "--draft", "--repo", REPO, "--base", "main",
            "--head", branch, "--title", f"[auto-fix] {WORKFLOW}", "--body", body)
    notify(f"Draft fix opened for {WORKFLOW} on main.\n{pr.strip()}\n"
           f"Confidence: {fix['confidence']}. Review it; I won't merge.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
