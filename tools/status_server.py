"""Status collector for the SophieScript2 reader (runs on VRQUEEN).

    python status_server.py            # listens on 0.0.0.0:8765
    python status_server.py 8765

The reader on the Gaming PC POSTs its state (JSON) to /status every ~0.25 s.

    GET /            -> live auto-refreshing page
    GET /latest      -> last status as text (what an agent polls)
    GET /log         -> last 200 reader.log lines pushed by the reader (if any)
    POST /status     -> the reader's status JSON

If the Gaming PC cannot reach VRQUEEN, ask Sophie to open the page
http://192.168.50.175:8765 on the Gaming PC itself (the reader also writes
status.json and reader.log next to its script).
"""
import json
import os
import sys
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

STATE = {"status": None, "received": 0, "count": 0}
HERE = os.path.dirname(os.path.abspath(__file__))
LOGFILE = os.path.join(HERE, "reader_status_log.jsonl")


def fmt(s):
    if not s:
        return "no status received yet"
    t = s.get("target", {})
    ch = s.get("chosen")
    sc = s.get("scan") or {}
    lines = [
        f"scan={sc.get('state')} channels={sc.get('found')}/{sc.get('total')} "
        f"anchor_ok={sc.get('anchor_ok')} hits={sc.get('hits')} "
        f"last_scan={sc.get('last_secs')}s rescans={sc.get('rescans')} at={sc.get('clock')}",
        f"clock={s.get('clock')} pid={s.get('pid')} age={time.time() - STATE['received']:.1f}s"
        if STATE["received"] else f"clock={s.get('clock')}",
        f"enabled={s.get('enabled')} combat={s.get('inCombat')} dead={s.get('dead')}",
        f"hp={s.get('hp')}/{s.get('hpMax')} rage={s.get('rage')}/{s.get('rageMax')}",
        f"target={t.get('name')!r} exists={t.get('exists')} enemy={t.get('enemy')} "
        f"hp={t.get('hp')}/{t.get('hpMax')} auras={t.get('auras')}",
        f"playerAuras={s.get('playerAuras')}",
        f"enemies={s.get('enemyCount')} plates={s.get('nameplateCount')} inMelee={s.get('petCount')}",
        f"mask={s.get('mask')} ({s.get('mask', 0):020b})",
        f"chosen={ch} presses={s.get('presses')} last={s.get('lastPress')}",
    ]
    for i, p in enumerate(s.get("plates") or [], 1):
        lines.append(f"  np{i} {p['name']!r} enemy={p['enemy']} hp={p['hp']}/{p['hpMax']} "
                     f"range={p['inRange']} auras={p['auras']}")
    return "\n".join(lines)


PAGE = """<!doctype html><meta charset=utf-8><title>SophieScript2 live</title>
<style>body{background:#111;color:#ddd;font:13px/1.45 Consolas,monospace;margin:16px}
pre{white-space:pre-wrap} .on{color:#5f5} .off{color:#f66} a{color:#8cf}
#scan{font:bold 15px Consolas,monospace;padding:8px 12px;margin:8px 0;border-radius:4px;
      background:#222;border-left:6px solid #888}
#scan.ok{border-color:#5f5;color:#5f5} #scan.scanning{border-color:#fc5;color:#fc5}
#scan.stale,#scan.lost{border-color:#f66;color:#f66} #scan.starting{border-color:#888}
#scan small{color:#aaa;font-weight:normal;margin-left:10px}</style>
<h2>SophieScript2 - live reader status</h2>
<div id=scan>loading...</div>
<div id=s>loading...</div>
<p><a href="/latest">/latest</a></p>
<script>
async function tick(){
  try{
    const j = await (await fetch('/json')).json();
    const sc = j.scan || {};
    const el = document.getElementById('scan');
    const st = sc.state || 'nodata';
    el.className = st;
    const txt = {
      ok: 'READER OK - beacon found, pressing keys',
      scanning: 'READER SCANNING memory for the beacon...',
      stale: 'BEACON UNREADABLE - waiting to rescan',
      lost: 'BEACON NOT FOUND - WoW restarted or addon not loaded?',
      starting: 'READER STARTING'
    }[st] || ('READER: ' + st);
    el.innerHTML = txt + '<small>channels ' + (sc.found||0) + '/' + (sc.total||0) +
      ' | anchor ' + (sc.anchor_ok ? 'ok' : 'bad') +
      ' | last scan ' + (sc.last_secs==null ? '-' : sc.last_secs + 's') +
      ' | rescans ' + (sc.rescans||0) + ' at ' + (sc.clock||'-') + '</small>';
    const r = await fetch('/latest');
    document.getElementById('s').textContent = await r.text();
  }catch(e){ document.getElementById('s').textContent = 'error: '+e; }
}
tick(); setInterval(tick, 500);
</script>
"""


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _send(self, code, body, ctype="text/plain; charset=utf-8"):
        b = body.encode("utf-8") if isinstance(body, str) else body
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(b)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(b)

    def do_POST(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b"{}"
        try:
            data = json.loads(raw.decode("utf-8"))
        except Exception:
            self._send(400, "bad json")
            return
        STATE["status"] = data
        STATE["received"] = time.time()
        STATE["count"] += 1
        try:
            with open(LOGFILE, "a", encoding="utf-8") as f:
                f.write(json.dumps(data) + "\n")
            # trim in one go: the kept tail (5000 rows) is already ~7 MB, so a
            # 4 MB threshold made this rewrite the whole file on every POST
            if os.path.getsize(LOGFILE) > 16_000_000:
                with open(LOGFILE, "r", encoding="utf-8") as f:
                    tail = f.readlines()[-5000:]
                with open(LOGFILE, "w", encoding="utf-8") as f:
                    f.writelines(tail)
        except OSError:
            pass
        self._send(200, "ok")

    def do_GET(self):
        if self.path.startswith("/latest"):
            self._send(200, fmt(STATE["status"]))
        elif self.path.startswith("/status"):
            self._send(200, fmt(STATE["status"]))
        elif self.path.startswith("/json"):
            self._send(200, json.dumps(STATE["status"] or {}), "application/json")
        else:
            self._send(200, PAGE, "text/html; charset=utf-8")


def main():
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    srv = ThreadingHTTPServer(("0.0.0.0", port), H)
    print(f"status server on http://0.0.0.0:{port}  (page /, text /latest)", flush=True)
    srv.serve_forever()


if __name__ == "__main__":
    main()
