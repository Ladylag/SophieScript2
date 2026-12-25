"""Live status reporting for ss2reader (for remote debugging).

Two things, both optional and both failure-tolerant:

* ``status.json`` next to this file, rewritten a few times a second, so the
  current state can be read from disk on the Gaming PC.
* an HTTP POST of the same JSON to a collector (default
  http://192.168.50.175:8765/status -- the ``tools/status_server.py`` on
  VRQUEEN) so the dev box can watch the Gaming PC live.  Set SS2_PUSH=none
  or pass --push none to turn it off.

``reader.log`` gets one line per press, per state change and per error.
"""
import json
import os
import threading
import time
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_PUSH = os.environ.get("SS2_PUSH", "http://192.168.50.175:8765/status")


class Monitor:
    def __init__(self, push_url=None, status_path=None, log_path=None):
        self.push_url = DEFAULT_PUSH if push_url is None else push_url
        if self.push_url and self.push_url.lower() in ("none", "off", ""):
            self.push_url = None
        self.status_path = status_path or os.path.join(HERE, "status.json")
        self.log_path = log_path or os.path.join(HERE, "reader.log")
        self._lock = threading.Lock()
        self._latest = None
        self._busy = False
        self._last_log = ""
        self._log_size = 0
        try:
            self._log_size = os.path.getsize(self.log_path)
        except OSError:
            pass

    # -- log -------------------------------------------------------------
    def log(self, msg):
        line = f"{time.strftime('%H:%M:%S')} {msg}"
        if line == self._last_log:
            return
        self._last_log = line
        try:
            with open(self.log_path, "a", encoding="utf-8") as f:
                f.write(line + "\n")
            self._log_size += len(line) + 1
            if self._log_size > 2_000_000:          # keep the log small
                with open(self.log_path, "r", encoding="utf-8", errors="ignore") as f:
                    tail = f.readlines()[-2000:]
                with open(self.log_path, "w", encoding="utf-8") as f:
                    f.writelines(tail)
                self._log_size = sum(len(x) for x in tail)
        except OSError:
            pass

    # -- status ----------------------------------------------------------
    def status(self, payload):
        payload = dict(payload)
        payload["time"] = time.time()
        payload["clock"] = time.strftime("%H:%M:%S")
        with self._lock:
            self._latest = payload
        try:
            tmp = self.status_path + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(payload, f)
            os.replace(tmp, self.status_path)
        except OSError:
            pass
        if self.push_url and not self._busy:
            self._busy = True
            threading.Thread(target=self._push, daemon=True).start()

    def _push(self):
        try:
            with self._lock:
                body = json.dumps(self._latest).encode("utf-8")
            req = urllib.request.Request(self.push_url, data=body,
                                         headers={"Content-Type": "application/json"})
            urllib.request.urlopen(req, timeout=1.0).read()
        except Exception:
            pass
        finally:
            self._busy = False
