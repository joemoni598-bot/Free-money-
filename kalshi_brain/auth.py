"""Access control for viewing the dashboard from a phone or another device.

* The computer running the recorder is trusted only when the browser addresses it as
  localhost / 127.0.0.1 / [::1], which also defeats DNS-rebinding tricks.
* Everyone else must enter the 8-digit access code shown in the recorder window.
  A correct code sets a random 256-bit session cookie (HttpOnly, SameSite=Strict, 30 days).
* Brute force is capped: 5 wrong codes from one device lock it out for 15 minutes,
  and 30 wrong codes in an hour from anywhere pause all logins for an hour.
"""

from __future__ import annotations

import hashlib
import hmac
import json
import secrets
import threading
import time
from pathlib import Path

SESSION_COOKIE = "kb_session"
SESSION_DAYS = 30
PER_IP_FAILS, PER_IP_WINDOW, PER_IP_LOCK = 5, 600, 900
GLOBAL_FAILS, GLOBAL_WINDOW = 30, 3600

LOCAL_IPS = {"127.0.0.1", "::1"}
LOCAL_HOSTS = {"localhost", "127.0.0.1", "[::1]", "::1"}


def _h(token: str) -> str:
    return hashlib.sha256(token.encode()).hexdigest()


def host_name(host_header: str | None) -> str:
    h = (host_header or "").strip().lower()
    if h.startswith("["):
        return h.split("]")[0] + "]"
    return h.rsplit(":", 1)[0] if h.count(":") == 1 else h


def is_local(client_ip: str, host_header: str | None) -> bool:
    ip = client_ip[7:] if client_ip.startswith("::ffff:") else client_ip
    return ip in LOCAL_IPS and host_name(host_header) in LOCAL_HOSTS


class Access:
    def __init__(self, data_dir: str | Path, new_code: bool = False):
        self.dir = Path(data_dir)
        self.dir.mkdir(parents=True, exist_ok=True)
        self.code_file = self.dir / "access_code.txt"
        self.sessions_file = self.dir / "sessions.json"
        self.lock = threading.Lock()
        if new_code or not self.code_file.exists():
            self.code = f"{secrets.randbelow(10 ** 8):08d}"
            self.code_file.write_text(self.code + "\n", encoding="utf-8")
            self.sessions = {}  # a new code signs every device out
            self._save()
        else:
            self.code = self.code_file.read_text(encoding="utf-8").strip()
            try:
                self.sessions = json.loads(self.sessions_file.read_text(encoding="utf-8"))
            except (OSError, ValueError):
                self.sessions = {}
        self.fails: dict[str, list[float]] = {}
        self.locked_until: dict[str, float] = {}
        self.global_fails: list[float] = []

    def _save(self) -> None:
        tmp = self.sessions_file.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.sessions), encoding="utf-8")
        tmp.replace(self.sessions_file)

    @property
    def pretty_code(self) -> str:
        return f"{self.code[:4]} {self.code[4:]}"

    def valid_session(self, token: str | None) -> bool:
        if not token:
            return False
        with self.lock:
            exp = self.sessions.get(_h(token))
            return bool(exp and exp > time.time())

    def login(self, ip: str, code: str) -> tuple[str | None, str]:
        """Returns (session token, '') on success, or (None, reason)."""
        now = time.time()
        code = "".join(ch for ch in (code or "") if ch.isdigit())
        with self.lock:
            self.global_fails = [t for t in self.global_fails if now - t < GLOBAL_WINDOW]
            if len(self.global_fails) >= GLOBAL_FAILS:
                return None, "Too many wrong codes on this network. Logins are paused for up to an hour."
            if self.locked_until.get(ip, 0) > now:
                mins = int((self.locked_until[ip] - now) // 60) + 1
                return None, f"Too many wrong codes. Try again in {mins} min."
            if hmac.compare_digest(code.encode(), self.code.encode()):
                self.fails.pop(ip, None)
                token = secrets.token_urlsafe(32)
                self.sessions = {k: v for k, v in self.sessions.items() if v > now}
                self.sessions[_h(token)] = now + SESSION_DAYS * 86400
                self._save()
                return token, ""
            f = [t for t in self.fails.get(ip, []) if now - t < PER_IP_WINDOW] + [now]
            self.fails[ip] = f
            self.global_fails.append(now)
            if len(f) >= PER_IP_FAILS:
                self.locked_until[ip] = now + PER_IP_LOCK
                self.fails[ip] = []
                return None, "Too many wrong codes. Try again in 15 min."
            return None, f"Wrong code. {PER_IP_FAILS - len(f)} tries left."

    def logout(self, token: str | None) -> None:
        if not token:
            return
        with self.lock:
            if self.sessions.pop(_h(token), None) is not None:
                self._save()


LOGIN_PAGE = """<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Kalshi Brain - sign in</title>
<style>
:root{--bg:#0a0d11;--panel:#10151b;--line:#26313c;--text:#dbe3ec;--dim:#75828f;--up:#3ddc84;--down:#ff4d61;
--mono:"JetBrains Mono","Cascadia Mono",Consolas,"Liberation Mono",Menlo,monospace;color-scheme:dark}
*{box-sizing:border-box}html,body{margin:0;background:var(--bg);color:var(--text);font:14px/1.5 var(--mono)}
main{min-height:100vh;display:grid;place-items:center;padding:16px}
form{width:min(380px,100%);background:var(--panel);border:1px solid var(--line);border-radius:12px;padding:22px}
h1{font-size:15px;letter-spacing:.08em;margin:0 0 4px}h1 span{color:var(--up)}
p{color:var(--dim);font-size:12px;margin:0 0 16px}
label{display:block;font-size:11px;letter-spacing:.1em;color:var(--dim);margin-bottom:6px}
input{width:100%;font:inherit;font-size:28px;letter-spacing:.25em;text-align:center;padding:10px;border-radius:8px;
border:1px solid var(--line);background:#0b1015;color:var(--text)}
input:focus{outline:2px solid var(--up);outline-offset:1px}
button{width:100%;margin-top:14px;font:inherit;font-weight:700;padding:12px;border:0;border-radius:8px;
background:var(--up);color:#04210f;cursor:pointer}
.err{color:var(--down);font-size:12px;margin:12px 0 0;min-height:1em}
</style></head><body><main>
<form method="post" action="/login" autocomplete="off">
<h1>KALSHI BRAIN <span>//</span> SIGN IN</h1>
<p>Enter the 8-digit access code shown in the recorder window on your computer.</p>
<label for="code">ACCESS CODE</label>
<input id="code" name="code" inputmode="numeric" pattern="[0-9 ]*" maxlength="9" autocomplete="one-time-code" autofocus required>
<button type="submit">Open dashboard</button>
<div class="err">__ERROR__</div>
</form></main></body></html>
"""
