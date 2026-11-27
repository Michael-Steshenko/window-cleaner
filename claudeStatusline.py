#!/usr/bin/env python3
import sys
import os
import json
import shutil
import subprocess
from datetime import datetime

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8", errors="replace")
if hasattr(sys.stdin, "reconfigure"):
    sys.stdin.reconfigure(encoding="utf-8", errors="replace")


def git_branch(path):
    try:
        out = subprocess.run(
            ["git", "--no-optional-locks", "branch", "--show-current"],
            cwd=path, capture_output=True, text=True, timeout=2,
        ).stdout.strip()
        return out
    except Exception:
        return ""


def worktree(data, path):
    """(name, linked): Claude Code's worktree name, else the git worktree root's
    folder name, and whether it's a linked worktree rather than the main checkout."""
    name = (data.get("worktree") or {}).get("name")
    if name:
        return name, True
    try:
        top, git_dir, common_dir = subprocess.run(
            ["git", "--no-optional-locks", "rev-parse",
             "--show-toplevel", "--absolute-git-dir", "--git-common-dir"],
            cwd=path, capture_output=True, text=True, timeout=2,
        ).stdout.split("\n")[:3]
        # A linked worktree's git dir is .git/worktrees/<name> inside the main
        # checkout's .git (the common dir); in the main checkout they're the same.
        same = os.path.normcase(os.path.abspath(git_dir)) == os.path.normcase(
            os.path.abspath(os.path.join(path, common_dir)))
        return os.path.basename(top.rstrip("/\\")), not same
    except Exception:
        return "", False


def remaining(bucket):
    """Percent left (100 - used), as in the antigravity statusline."""
    if not isinstance(bucket, dict) or bucket.get("used_percentage") is None:
        return None
    if float(bucket.get("resets_at") or 0) < datetime.now().timestamp():
        return "100%"  # cached window has already reset
    return f"{round(100 - float(bucket['used_percentage']))}%"


def reset_in(bucket):
    secs = bucket.get("resets_at")
    if secs is None:
        return "0h 0m"
    secs = max(0, int(float(secs) - datetime.now().timestamp()))
    d, h, m = secs // 86400, secs % 86400 // 3600, secs % 3600 // 60
    return f"{d}d {h}h" if d else f"{h}h {m}m"


# One cache per account: Claude Code passes CLAUDE_CONFIG_DIR through to the statusline command.
CACHE = os.path.join(os.environ.get("CLAUDE_CONFIG_DIR") or os.path.dirname(os.path.abspath(__file__)),
                     "statusline_cache.json")


def load_cache():
    try:
        with open(CACHE, encoding="utf-8") as f:
            return json.load(f)
    except Exception:
        return {}


def save_cache(cache):
    try:
        with open(CACHE, "w", encoding="utf-8") as f:
            json.dump(cache, f)
    except Exception:
        pass


def main():
    try:
        data = json.loads(sys.stdin.read())
    except Exception:
        data = {}

    # Claude Code omits rate limits, model and effort until the first response,
    # so fall back to the last values seen.
    cache = load_cache()
    fresh = {k: data[k] for k in ("rate_limits", "model", "effort") if data.get(k)}
    if fresh:
        cache.update(fresh)
        save_cache(cache)
    stale = not data.get("rate_limits")
    for k in ("rate_limits", "model", "effort"):
        if not data.get(k) and cache.get(k):
            data[k] = cache[k]

    ws = data.get("workspace") or {}
    path = ws.get("current_dir") or data.get("cwd") or os.getcwd()
    folder, linked = worktree(data, path)
    folder = folder or os.path.basename(path.rstrip("/\\")) or "unknown"
    branch = git_branch(path)

    icon = "" if linked else "🗀"  # nf-fa-tree
    left = f"{icon} {folder}"
    if branch:
        left += f" · ⎇ {branch}"
    used = (data.get("context_window") or {}).get("used_percentage") or 0
    left += f" · Ctx: {round(float(used))}%"

    rl = data.get("rate_limits") or {}
    usage = []
    for label, key in (("Week", "seven_day"), ("5h", "five_hour")):
        pct = remaining(rl.get(key))
        if pct:
            if stale:
                pct = "~" + pct  # last known value, refreshed after the first response
            usage.append(f"{label}: {pct} [{reset_in(rl[key])}]")
    if usage:
        left += " · " + " │ ".join(usage)

    model = ((data.get("model") or {}).get("display_name") or "").lower()
    if model and not model.startswith("claude"):
        model = f"claude {model}"
    effort = (data.get("effort") or {}).get("level")
    right = " · ".join(x for x in (model, effort) if x)

    cols = shutil.get_terminal_size((0, 0)).columns
    if not cols:
        try:
            cols = int(os.environ.get("COLUMNS", 0))
        except ValueError:
            cols = 0
    pad = cols - len(left) - len(right) - 6
    line = left + " " * pad + right if pad >= 2 else f"{left}  │  {right}"

    print(f"\033[90m{line}\033[0m", flush=True)


if __name__ == "__main__":
    main()
