#!/usr/bin/env python3
"""
MacAgentCompanion v2 — Zero-Audio Blocking PermissionRequest Notch Guard for Antigravity + CodeIsland.
MIT License.

Key Engineering Guarantees:
1. Uses held `PermissionRequest` connections via `codeisland-bridge` (instead of fire-and-forget `Notification`)
   so CodeIsland actually inserts into `permissionQueue` and physically expands the MacBook Notch card.
2. Enforces `smartSuppress = false`, `autoExpandOnPermission = true`, `hideInFullscreen = false`, and `soundEnabled = false`
   so the Notch ALWAYS pops open silently even when Antigravity (e.g. a browser tab or another chat tab) is frontmost.
3. Monitors ALL concurrent conversations & browser subagents simultaneously (not just the single newest transcript).
4. Detects `run_command` via exact `language_server` direct child-process invariant (`ps -axww`), plus `ask_question`,
   `webview_browser` (file upload / site-access prompts), out-of-workspace `write_file`/`edit_file`, and `call_mcp_tool`.
5. Auto-collapses within 0.3s once approved in Antigravity, and activates Antigravity if the user clicks "Allow" on the Notch card.
"""
import json
import os
import re
import socket
import subprocess
import time
from datetime import datetime, timezone

HOME = os.path.expanduser("~")
BRAIN_DIR = os.path.join(HOME, ".gemini", "antigravity", "brain")
BRIDGE_BIN = os.path.expanduser("~/.codeisland/codeisland-bridge")
BRIDGE_LOG = "/tmp/codeisland-bridge.log"
WATCH_LOG = os.path.expanduser("~/.codeisland/agy-watch.log")
UID = os.getuid()
SOCK_CANDIDATES = [f"/tmp/codeisland-{UID}.sock", f"/tmp/codeisland-{UID}/island.sock"]


def log_msg(msg: str):
    try:
        ts = time.strftime("%Y-%m-%d %H:%M:%S")
        os.makedirs(os.path.dirname(WATCH_LOG), exist_ok=True)
        with open(WATCH_LOG, "a", encoding="utf-8") as f:
            f.write(f"[{ts}] {msg}\n")
    except Exception:
        pass


def enforce_codeisland_prefs_and_app():
    prefs = [
        ("smartSuppress", "-bool", "false"),
        ("autoExpandOnPermission", "-bool", "true"),
        ("autoExpandOnQuestion", "-bool", "true"),
        ("hideInFullscreen", "-bool", "false"),
        ("soundEnabled", "-bool", "false"),
        ("soundApprovalNeeded", "-bool", "false"),
        ("soundBoot", "-bool", "false"),
        ("soundPromptSubmit", "-bool", "false"),
        ("soundSessionStart", "-bool", "false"),
        ("soundTaskComplete", "-bool", "false"),
        ("soundTaskError", "-bool", "false"),
    ]
    for k, t, v in prefs:
        try:
            subprocess.run(
                ["/usr/bin/defaults", "write", "com.codeisland.app", k, t, v],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                timeout=1.5,
            )
        except Exception:
            pass

    try:
        res = subprocess.run(["/bin/ps", "-axww", "-o", "command="], capture_output=True, text=True, timeout=2.0)
        if "CodeIsland.app/Contents/MacOS/CodeIsland" not in res.stdout and os.path.exists("/Applications/CodeIsland.app"):
            subprocess.run(["/usr/bin/open", "-g", "/Applications/CodeIsland.app"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except Exception:
        pass


def send_quick_event(event_name: str, payload: dict):
    raw_str = json.dumps(payload, ensure_ascii=False)
    if os.path.exists(BRIDGE_BIN):
        try:
            subprocess.run(
                [BRIDGE_BIN, "--source", "google-antigravity", "--event", event_name],
                input=raw_str,
                text=True,
                capture_output=True,
                timeout=1.5,
            )
            return
        except Exception:
            pass
    raw_bytes = raw_str.encode("utf-8")
    for sp in SOCK_CANDIDATES:
        if os.path.exists(sp):
            try:
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.settimeout(1.0)
                s.connect(sp)
                s.sendall(raw_bytes)
                s.shutdown(socket.SHUT_WR)
                s.close()
                break
            except Exception:
                pass


def activate_antigravity():
    try:
        subprocess.Popen(
            ["/usr/bin/open", "-a", "/Applications/Antigravity.app"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except Exception:
        pass


class HeldNotchAlert:
    def __init__(self, cid: str, key: str, kind_label: str, detail: str, cwd: str):
        self.cid = cid
        self.key = key
        safe_step = re.sub(r"[^A-Za-z0-9_-]", "-", key.split(":")[-1])
        self.alert_sid = f"agy-guard-{cid[:8]}-{safe_step}"
        self.cwd = cwd or HOME
        self.started_at = time.time()
        self.proc = None
        self._start(kind_label, detail)

    def _start(self, kind_label: str, detail: str):
        payload = json.dumps(
            {
                "hook_event_name": "PermissionRequest",
                "hookEventName": "PermissionRequest",
                "session_id": self.alert_sid,
                "sessionId": self.alert_sid,
                "cwd": self.cwd,
                "tool_name": kind_label,
                "tool_use_id": f"tu-{self.alert_sid}-{int(self.started_at)}",
                "tool_input": {
                    "待确认项": detail,
                    "操作提示": "点击 Allow 切回 Antigravity 确认（确认后 0.3s 自动收起）",
                },
                "_source": "google-antigravity",
            },
            ensure_ascii=False,
        )
        try:
            self.proc = subprocess.Popen(
                [BRIDGE_BIN, "--source", "google-antigravity", "--event", "PermissionRequest"],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                text=True,
            )
            self.proc.stdin.write(payload)
            self.proc.stdin.close()
            log_msg(f"OPENED Notch alert sid={self.alert_sid} kind={kind_label} detail={detail}")
        except Exception as e:
            log_msg(f"ERROR starting HeldNotchAlert: {e}")
            self.proc = None

    def check_user_clicked_notch_button(self) -> bool:
        if not self.proc:
            return True
        rc = self.proc.poll()
        if rc is None:
            return False
        out = ""
        try:
            out = self.proc.stdout.read() or ""
        except Exception:
            pass
        if '"allow"' in out:
            activate_antigravity()
        self._send_session_end()
        self.proc = None
        return True

    def close(self):
        if self.proc:
            try:
                if self.proc.poll() is None:
                    self.proc.terminate()
                    try:
                        self.proc.wait(timeout=0.4)
                    except Exception:
                        self.proc.kill()
            except Exception:
                pass
            self.proc = None
        self._send_session_end()

    def _send_session_end(self):
        send_quick_event(
            "SessionEnd",
            {
                "hook_event_name": "SessionEnd",
                "hookEventName": "SessionEnd",
                "session_id": self.alert_sid,
                "sessionId": self.alert_sid,
                "cwd": self.cwd,
                "_source": "google-antigravity",
            },
        )


def parse_etime_seconds(etime_str: str) -> int:
    s = (etime_str or "").strip()
    if not s:
        return 999999
    days = 0
    if "-" in s:
        d_part, s = s.split("-", 1)
        try:
            days = int(d_part)
        except ValueError:
            days = 0
    try:
        nums = [int(p) for p in s.split(":")]
    except ValueError:
        return 999999
    if len(nums) == 3:
        return days * 86400 + nums[0] * 3600 + nums[1] * 60 + nums[2]
    if len(nums) == 2:
        return days * 86400 + nums[0] * 60 + nums[1]
    return 999999


def count_active_language_server_exec_children() -> int:
    try:
        res = subprocess.run(
            ["/bin/ps", "-axww", "-o", "pid=,ppid=,etime=,command="],
            capture_output=True,
            text=True,
            timeout=1.5,
        )
    except Exception:
        return 0

    ls_pids = set()
    rows = []
    for ln in res.stdout.splitlines():
        parts = ln.strip().split(None, 3)
        if len(parts) < 4:
            continue
        try:
            pid, ppid = int(parts[0]), int(parts[1])
        except ValueError:
            continue
        rows.append((pid, ppid, parse_etime_seconds(parts[2]), parts[3]))
        if "Antigravity.app/Contents/Resources/bin/language_server" in parts[3]:
            ls_pids.add(pid)

    if not ls_pids:
        return 0

    ignore_substrings = (
        "Antigravity Helper",
        "codeisland-bridge",
        "agy-hook-wrapper.py",
    )
    active = 0
    for pid, ppid, etime_s, cmd in rows:
        if ppid in ls_pids:
            if any(ig in cmd for ig in ignore_substrings) or etime_s > 1800:
                continue
            active += 1
    return active


def has_recent_background_task(cid: str, since_ts: float) -> bool:
    task_dir = os.path.join(BRAIN_DIR, cid, ".system_generated", "tasks")
    if not os.path.isdir(task_dir):
        return False
    try:
        for fn in os.listdir(task_dir):
            if os.path.getmtime(os.path.join(task_dir, fn)) >= since_ts - 1.5:
                return True
    except OSError:
        pass
    return False


def parse_bridge_open_tools() -> dict:
    if not os.path.exists(BRIDGE_LOG):
        return {}
    try:
        with open(BRIDGE_LOG, "rb") as f:
            f.seek(0, os.SEEK_END)
            sz = f.tell()
            f.seek(max(0, sz - 98304))
            if sz > 98304:
                f.readline()
            lines = f.read().decode("utf-8", errors="ignore").splitlines()
    except Exception:
        return {}

    in_flight = {}
    pat = re.compile(
        r"^\[(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})Z\]\s+hook event=\S+\s+normalized=(\S+)\s+source=google-antigravity\s+session=(\S+)\s+tool=(\S+)"
    )
    now = time.time()
    for ln in lines:
        m = pat.match(ln)
        if not m:
            continue
        ts_str, norm, sid, tool = m.groups()
        if sid.startswith("agy-guard-"):
            continue
        try:
            ep = datetime.strptime(ts_str, "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc).timestamp()
        except Exception:
            continue
        if norm == "PreToolUse":
            in_flight[sid] = (tool, ep)
        elif norm in ("Stop", "SessionEnd"):
            in_flight.pop(sid, None)
        elif norm == "PostToolUse" and sid in in_flight and in_flight[sid][0] == tool:
            in_flight.pop(sid, None)
    return {sid: val for sid, val in in_flight.items() if (now - val[1]) < 1200}


def active_transcripts(extra_cids: set) -> list:
    if not os.path.isdir(BRAIN_DIR):
        return []
    now = time.time()
    out = []
    try:
        for d in os.listdir(BRAIN_DIR):
            if d.startswith("."):
                continue
            p = os.path.join(BRAIN_DIR, d, ".system_generated", "logs", "transcript.jsonl")
            try:
                m = os.path.getmtime(p)
            except OSError:
                continue
            if (now - m) < 1200 or d in extra_cids:
                out.append((d, p, m))
    except OSError:
        pass
    return out


def tail_steps(path: str) -> list:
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


def classify_pending_gate(cid: str, pending_tcs: list, t0: float, exec_children: int, open_run_cmds: int):
    for tc in pending_tcs:
        name = tc.get("name", "")
        args = tc.get("args") or {}

        if name == "ask_question":
            q_text = "有个问题选项等待你确认"
            qs = args.get("questions")
            if isinstance(qs, list) and qs and isinstance(qs[0], dict):
                q_raw = str(qs[0].get("question", "")).strip()
                if q_raw:
                    q_text = q_raw[:70]
            return ("等待选择确认", q_text, 0.8, True)

        if name == "run_command":
            summary = str(args.get("toolSummary") or args.get("CommandLine") or "终端命令").strip().splitlines()[0][:65]
            bg_running = has_recent_background_task(cid, t0)
            blocked = (not bg_running) and (exec_children < max(1, open_run_cmds))
            return ("需要点 Allow 授权", f"终端命令：{summary}", 2.0, blocked)

        if name in ("write_file", "edit_file"):
            target_path = os.path.basename(str(args.get("Path", "文件")))
            return ("需要点 Allow 授权", f"写入工作区外文件：{target_path}", 2.2, True)

        if name == "webview_browser":
            script = str(args.get("script") or "")
            intention = str(args.get("intention") or "浏览器页面操作").strip()[:65]
            is_upload = any(k in script for k in ("setInputFiles", "setFiles", "filechooser"))
            return ("需要点浏览器确认", f"{'上传文件授权' if is_upload else '站点访问确认'}：{intention}", 5.5 if is_upload else 22.0, True)

        if name == "call_mcp_tool":
            return ("需要点 Allow 授权", f"插件调用：{args.get('ServerName', 'MCP')}.{args.get('ToolName', '')}", 6.0, True)

    return None


def main():
    enforce_codeisland_prefs_and_app()
    log_msg("agy-watch v2 started")
    handled_keys = set()
    pending_since = {}
    active_alerts = {}
    first_pass = True
    last_pref_sync = time.time()

    while True:
        now = time.time()
        if now - last_pref_sync >= 45.0:
            enforce_codeisland_prefs_and_app()
            last_pref_sync = now

        for cid in list(active_alerts.keys()):
            if active_alerts[cid].check_user_clicked_notch_button():
                active_alerts.pop(cid, None)

        bridge_in_flight = parse_bridge_open_tools()
        open_run_cmds = sum(1 for t, _ in bridge_in_flight.values() if t == "run_command")
        exec_children = count_active_language_server_exec_children()
        extra_cids = set(bridge_in_flight.keys()) | set(active_alerts.keys())
        seen_cids = set()

        for cid, path, mtime in active_transcripts(extra_cids):
            seen_cids.add(cid)
            steps = tail_steps(path)
            planners = [i for i, s in enumerate(steps) if s.get("type") == "PLANNER_RESPONSE"]
            if not planners:
                continue

            idx = planners[-1]
            pl = steps[idx]
            step_no = pl.get("step_index", idx)
            key = f"{cid}:{step_no}"
            tcs = pl.get("tool_calls") or []
            trailing = steps[idx + 1:]
            done_n = sum(1 for s in trailing if s.get("type") == "GENERIC")

            still_pending_tcs = tcs[done_n:] if (tcs and done_n < len(tcs)) else []
            if not still_pending_tcs and cid in bridge_in_flight:
                b_tool, b_ep = bridge_in_flight[cid]
                if now - b_ep >= 0.8:
                    key = f"{cid}:bridge-{b_tool}-{int(b_ep)}"
                    still_pending_tcs = [{"name": b_tool, "args": {}}]

            if first_pass:
                handled_keys.add(key)
                continue

            if still_pending_tcs:
                b_ep = bridge_in_flight.get(cid, (None, mtime))[1]
                t0 = pending_since.setdefault(key, min(now, max(mtime, b_ep)))
                gate = classify_pending_gate(cid, still_pending_tcs, t0, exec_children, open_run_cmds)

                if cid in active_alerts and (gate is None or not gate[3]):
                    active_alerts.pop(cid).close()
                    continue

                if gate and key not in handled_keys:
                    kind_label, detail, threshold, is_blocked = gate
                    if not is_blocked:
                        if any(tc.get("name") == "run_command" for tc in still_pending_tcs):
                            handled_keys.add(key)
                    elif (now - t0) >= threshold:
                        handled_keys.add(key)
                        if cid in active_alerts:
                            active_alerts.pop(cid).close()
                        active_alerts[cid] = HeldNotchAlert(cid, key, kind_label, detail, HOME)
            else:
                if cid in active_alerts:
                    active_alerts.pop(cid).close()

        for cid in list(active_alerts.keys()):
            if cid not in seen_cids:
                active_alerts.pop(cid).close()

        first_pass = False
        time.sleep(0.3)


if __name__ == "__main__":
    main()
