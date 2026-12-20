#!/usr/bin/env python3
"""CI auto-fix (host-run): ask a model for a fix to a failed main CI run, open a DRAFT PR.

Run by a watcher on the Hermes host, inside a dedicated clone (never the main working copy).
Stdlib only. Never merges, never touches .github/ or .env files, and only edits files that
already exist. If the model is not confident or the patch is invalid, it reports and stops.

Env: REPO, RUN_ID, HEAD_SHA, WORKFLOW_NAME, NVIDIA_API_KEY, AUTO_FIX_MODEL, DRY_RUN (1 = no push).
Prints one line per outcome for the watcher to forward to Telegram.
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
MODEL = os.environ.get("AUTO_FIX_MODEL", "")
OPENROUTER_KEY = os.environ.get("OPENROUTER_API_KEY", "")
NVIDIA_KEY = os.environ.get("NVIDIA_API_KEY", "")
# OpenRouter is preferred when its key is set; NVIDIA NIM is the fallback. Both are OpenAI-compatible.
if OPENROUTER_KEY:
    API_KEY, ENDPOINT = OPENROUTER_KEY, "https://openrouter.ai/api/v1/chat/completions"
else:
    API_KEY, ENDPOINT = NVIDIA_KEY, "https://integrate.api.nvidia.com/v1/chat/completions"
DRY_RUN = os.environ.get("DRY_RUN") == "1"
RUN_URL = f"https://github.com/{REPO}/actions/runs/{RUN_ID}"
MAX_LOG = 20000
MAX_FILE = 20000
MAX_FILES = 8


def sh(*args, check=True, input_text=None):
    return subprocess.run(args, check=check, text=True, capture_output=True,
                          input=input_text).stdout


def failed_log():
    return sh("gh", "run", "view", RUN_ID, "--repo", REPO, "--log-failed", check=False)[-MAX_LOG:]


def candidate_files(log):
    paths = set()
    for m in re.finditer(r"([A-Za-z0-9_./-]+\.[A-Za-z0-9]+)", log):
        p = m.group(1).lstrip("./")
        if safe_path(p):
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
        "\"summary\": str, \"files\": [{\"path\": str, \"content\": str}]} where each file is "
        "the FULL new content of an existing file. Use low confidence and empty files if the "
        "fix is unclear.\n\n"
        f"FAILED LOG (tail):\n{log}\n\nFILES:\n{json.dumps(blobs)}"
    )
    body = json.dumps({"model": MODEL, "max_tokens": 8000,
                       "messages": [{"role": "user", "content": prompt}]}).encode()
    req = urllib.request.Request(ENDPOINT, data=body, headers={
        "Authorization": f"Bearer {API_KEY}", "Content-Type": "application/json"})
    resp = json.loads(urllib.request.urlopen(req, timeout=180).read())
    text = resp["choices"][0]["message"]["content"]
    m = re.search(r"\{.*\}", text, re.S)
    return json.loads(m.group(0)) if m else {"confidence": "low", "files": []}


def safe_path(p):
    return (isinstance(p, str) and p and not p.startswith("/") and ".." not in p
            and not p.startswith(".github/") and not p.split("/")[-1].startswith(".env")
            and os.path.isfile(p))


def main():
    if not API_KEY or not MODEL:
        print(f"auto-fix not configured (NVIDIA_API_KEY or AUTO_FIX_MODEL missing); "
              f"{WORKFLOW} failed: {RUN_URL}")
        return 0
    sh("git", "checkout", "-q", HEAD_SHA)
    log = failed_log()
    files = candidate_files(log)
    fix = ask_model(log, files)
    edits = [f for f in fix.get("files", []) if safe_path(f.get("path"))]
    if fix.get("confidence") not in ("high", "medium") or not edits:
        print(f"CI failed on main: {WORKFLOW}. No confident fix, please look.\n{RUN_URL}\n\n"
              f"Log tail:\n{log[-1200:]}")
        return 0
    branch = f"hermes/auto-fix-{RUN_ID}"
    if DRY_RUN:
        print(f"DRY RUN: would open draft PR {branch} with {len(edits)} file(s): "
              f"{[f['path'] for f in edits]}. Summary: {fix.get('summary', '')[:200]}")
        return 0
    sh("git", "checkout", "-q", "-b", branch)
    for f in edits:
        with open(f["path"], "w", encoding="utf-8") as fh:
            fh.write(f["content"])
    sh("git", "add", "--", *[f["path"] for f in edits])
    sh("git", "commit", "-q", "-m", f"fix(ci): {fix.get('summary', 'auto-fix')[:60]}")
    sh("git", "push", "-q", "-u", "origin", branch)
    body = (f"Proposed fix for failed run {RUN_URL}\n\n{fix.get('summary', '')}\n\n"
            f"Confidence: {fix['confidence']}. Draft only. Review before marking ready. "
            "This bot never merges.")
    pr = sh("gh", "pr", "create", "--draft", "--repo", REPO, "--base", "main",
            "--head", branch, "--title", f"[auto-fix] {WORKFLOW}", "--body", body)
    print(f"Draft fix opened for {WORKFLOW} on main: {pr.strip()}\n"
          f"Confidence: {fix['confidence']}. Review it; I won't merge.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
