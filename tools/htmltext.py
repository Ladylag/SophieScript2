import re, html, sys
path = sys.argv[1]
start = sys.argv[2] if len(sys.argv) > 2 else None
n = int(sys.argv[3]) if len(sys.argv) > 3 else 4000
t = open(path, encoding="utf-8", errors="ignore").read()
t = re.sub(r"<script.*?</script>|<style.*?</style>", "", t, flags=re.S)
t = re.sub(r"<[^>]+>", " ", t)
t = html.unescape(t)
t = re.sub(r"\s+", " ", t)
i = 0
if start:
    j = t.lower().find(start.lower())
    i = j if j >= 0 else 0
print(t[i:i + n])
