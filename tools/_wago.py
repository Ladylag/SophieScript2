import html as H
import json
import re
import urllib.request

req = urllib.request.Request("https://wago.tools/db2?build=12.1.7.71586", headers={"User-Agent": "Mozilla/5.0"})
page = urllib.request.urlopen(req, timeout=60).read().decode("utf-8", "replace")
m = re.search(r'data-page="([^"]+)"', page)
props = json.loads(H.unescape(m.group(1)))["props"]
tables = list(props["tables"].values())
print([t for t in tables if "Template" in t or "template" in t])
print([t for t in tables if t.lower().startswith("npc") or "Npc" in t])
print([t for t in tables if "Cast" in t][:30])
