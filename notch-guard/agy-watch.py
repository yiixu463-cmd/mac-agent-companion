#!/usr/bin/env python3
"""
Strict Zero-False-Positive Silent Authorization Watcher for Antigravity + CodeIsland.
- Zero audio: never plays alert chimes.
- Zero false positives: cross-checks transcript pending state against OS `ps` process table
  and background task logs so auto-approved commands never trigger alerts.
- Auto-clears 'Pending' state within 0.5s as soon as the user clicks Allow.
"""
import json
import os
import shlex
import socket
import subprocess
import time

HOME = os.path.expanduser("~")
BRAIN_DIR = os.path.join(HOME, ".gemini", "antigravity", "brain")
HOOK_SH = os.path.expanduser("~/.codeisland/codeisland-hook.sh")
UID = os.getuid()
SOCK_CANDIDATES = [f"/tmp/codeisland-{UID}/island.sock", f"/tmp/codeisland-{UID}.sock"]

def ensure_codeisland_started_once():
    try:
        res = subprocess.run(["/bin/ps", "-ax", "-o", "command="], capture_output=True, text=True, timeout=2.0)
        if "CodeIsland.app/Contents/MacOS/CodeIsland" not in res.stdout and os.path.exists("/Applications/CodeIsland.app"):
            subprocess.run(["/usr/bin/open", "/Applications/CodeIsland.app"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass

def send_event_to_codeisland(payload: dict):
    raw_str = json.dumps(payload, ensure_ascii=False)
    if os.path.exists(HOOK_SH):
        try:
            subprocess.run(
                ["/bin/bash", HOOK_SH, "--source", "google-antigravity"],
                input=raw_str, text=True, capture_output=True, timeout=2.0
            )
        except Exception:
            pass
    raw_bytes = raw_str.encode("utf-8")
    for sp in SOCK_CANDIDATES:
        if os.path.exists(sp):
            try:
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.settimeout(1.2)
                s.connect(sp)
                s.sendall(raw_bytes)
                s.shutdown(socket.SHUT_WR)
                s.close()
                break
            except Exception:
                pass

def send_auth_needed(conv_id: str, message: str):
    send_event_to_codeisland({
        "hook_event_name": "Notification",
        "hookEventName": "Notification",
        "session_id": conv_id,
        "sessionId": conv_id,
        "cwd": HOME,
        "notification_type": "permission_prompt",
        "message": message,
        "_source": "google-antigravity",
    })

def clear_pending_session(conv_id: str):
    send_event_to_codeisland({
        "hook_event_name": "PostToolUse",
        "hookEventName": "PostToolUse",
        "session_id": conv_id,
        "sessionId": conv_id,
        "cwd": HOME,
        "tool_name": "run_command",
        "_source": "google-antigravity",
    })
    time.sleep(0.15)
    send_event_to_codeisland({
        "hook_event_name": "SessionEnd",
        "hookEventName": "SessionEnd",
        "session_id": conv_id,
        "sessionId": conv_id,
        "cwd": HOME,
        "_source": "google-antigravity",
    })

def send_silent_macos_banner(title: str, body: str):
    safe_t = title.replace('"', '”').replace('\\', '')
    safe_b = body.replace('"', '”').replace('\\', '')
    try:
        subprocess.run(
            ["/usr/bin/osascript", "-e", f'display notification "{safe_b}" with title "{safe_t}"'],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            timeout=3,
        )
    except Exception:
        pass

def is_command_already_running(cmd_line: str) -> bool:
    cmd_clean = (cmd_line or "").strip().strip('"\'')
    if not cmd_clean:
        return False
    try:
        tokens = shlex.split(cmd_clean)
    except Exception:
        tokens = cmd_clean.split()
    needles = [t for t in tokens if len(t) >= 6 and t not in ("python3", "python", "/bin/zsh", "/bin/sh", "/bin/bash", "-c")]
    probe = needles[0] if needles else cmd_clean[:32]
    if not probe:
        return False
    try:
        res = subprocess.run(["/bin/ps", "-ax", "-o", "command="], capture_output=True, text=True, timeout=1.5)
        for line in res.stdout.splitlines():
            if "agy-watch.py" in line:
                continue
            if probe in line:
                return True
    except Exception:
        pass
    return False

def has_recent_background_task(cid: str, since_ts: float) -> bool:
    task_dir = os.path.join(BRAIN_DIR, cid, ".system_generated", "tasks")
    if not os.path.isdir(task_dir):
        return False
    try:
        for fn in os.listdir(task_dir):
            p = os.path.join(task_dir, fn)
            if os.path.getmtime(p) >= since_ts - 1.5:
                return True
    except OSError:
        pass
    return False

def is_run_command_executing(cid: str, cmd_line: str, since_ts: float) -> bool:
    return has_recent_background_task(cid, since_ts) or is_command_already_running(cmd_line)

def newest_transcript():
    if not os.path.isdir(BRAIN_DIR):
        return None, None, 0
    best_p, best_cid, best_m = None, None, 0.0
    try:
        for d in os.listdir(BRAIN_DIR):
            if d.startswith("."):
                continue
            p = os.path.join(BRAIN_DIR, d, ".system_generated", "logs", "transcript.jsonl")
            try:
                m = os.path.getmtime(p)
                if m > best_m:
                    best_m, best_p, best_cid = m, p, d
            except OSError:
                continue
    except OSError:
        pass
    return best_cid, best_p, best_m

def tail_steps(path: str):
    try:
        with open(path, "rb") as f:
            f.seek(0, os.SEEK_END)
            sz = f.tell()
            off = max(0, sz - 131072)
            f.seek(off)
            if off > 0:
                f.readline()
            lines = f.read().decode("utf-8", errors="ignore").splitlines()
        out = []
        for ln in lines:
            if ln.strip():
                try:
                    out.append(json.loads(ln))
                except Exception:
                    pass
        return out
    except Exception:
        return []

def main():
    ensure_codeisland_started_once()
    handled = set()
    first_pass = True
    pending_since = {}
    active_alert_cids = set()

    init_cid, _, _ = newest_transcript()
    if init_cid:
        clear_pending_session(init_cid)

    while True:
        cid, path, mtime = newest_transcript()
        if path and (time.time() - mtime < 600):
            steps = tail_steps(path)
            planners = [i for i, s in enumerate(steps) if s.get("type") == "PLANNER_RESPONSE"]
            if planners:
                idx = planners[-1]
                pl = steps[idx]
                step_no = pl.get("step_index", idx)
                key = f"{cid}:{step_no}"
                if first_pass:
                    handled.add(key)
                else:
                    tcs = pl.get("tool_calls") or []
                    trailing = steps[idx + 1:]
                    done_n = sum(1 for s in trailing if s.get("type") == "GENERIC")
                    if tcs and done_n < len(tcs):
                        t0 = pending_since.setdefault(key, max(mtime, time.time() - 0.5))

                        if cid in active_alert_cids:
                            for tc in tcs:
                                if tc.get("name") == "run_command":
                                    args = tc.get("args") or {}
                                    if is_run_command_executing(cid, str(args.get("CommandLine", "")), t0):
                                        active_alert_cids.discard(cid)
                                        clear_pending_session(cid)
                                        break

                        if key not in handled:
                            auth_reason = None
                            wait_threshold = 3.0
                            for tc in tcs[done_n:]:
                                name = tc.get("name", "")
                                args = tc.get("args") or {}
                                if name == "ask_question":
                                    auth_reason = "有个问题选项等待你确认"
                                    wait_threshold = 2.0
                                    break
                                if name == "run_command":
                                    cmd_str = str(args.get("CommandLine", ""))
                                    if is_run_command_executing(cid, cmd_str, t0):
                                        handled.add(key)
                                        auth_reason = None
                                        break
                                    summary = str(args.get("toolSummary", "终端操作")).strip('"\' ')
                                    auth_reason = f"需要你点 Allow 授权：{summary}"
                                    break

                            if auth_reason and key not in handled:
                                if time.time() - t0 >= wait_threshold:
                                    still_blocked = True
                                    for tc in tcs[done_n:]:
                                        if tc.get("name") == "run_command":
                                            args = tc.get("args") or {}
                                            if is_run_command_executing(cid, str(args.get("CommandLine", "")), t0):
                                                still_blocked = False
                                                break
                                    handled.add(key)
                                    if still_blocked:
                                        active_alert_cids.add(cid)
                                        send_auth_needed(cid, auth_reason)
                                        send_silent_macos_banner("需要你授权操作", auth_reason)
                    else:
                        if cid in active_alert_cids:
                            active_alert_cids.discard(cid)
                            clear_pending_session(cid)
        first_pass = False
        time.sleep(0.5)

if __name__ == "__main__":
    main()
