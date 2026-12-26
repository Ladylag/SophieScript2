import re
import sys
import urllib.request

sys.stdout.reconfigure(encoding="utf-8", errors="replace")
req = urllib.request.Request("https://warcraft.wiki.gg/wiki/API:UnitChannelInfo", headers={"User-Agent": "Mozilla/5.0 (research)"})
html = urllib.request.urlopen(req, timeout=60).read().decode("utf-8", "replace")
t = re.sub(r"<[^>]+>", " ", html)
t = re.sub(r"\s+", " ", t)
i = t.find("Returns name")
print(t[i:i + 1500])
