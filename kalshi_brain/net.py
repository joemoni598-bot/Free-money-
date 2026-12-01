"""Tiny JSON-over-HTTPS helper built on the standard library."""

from __future__ import annotations

import json
import urllib.error
import urllib.request

USER_AGENT = "kalshi-brain-recorder/1.0 (read-only)"


class FetchError(RuntimeError):
    def __init__(self, msg: str, status: int | None = None, retry_after: float | None = None):
        super().__init__(msg)
        self.status = status
        self.retry_after = retry_after


def get_json(url: str, timeout: float = 5.0):
    req = urllib.request.Request(
        url, headers={"User-Agent": USER_AGENT, "Accept": "application/json"}
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as e:
        retry = None
        try:
            retry = float(e.headers.get("Retry-After")) if e.headers and e.headers.get("Retry-After") else None
        except (TypeError, ValueError):
            pass
        raise FetchError(f"HTTP {e.code} from {url}", status=e.code, retry_after=retry) from e
    except (urllib.error.URLError, TimeoutError, OSError, ValueError) as e:
        raise FetchError(f"{type(e).__name__}: {e} ({url})") from e
