import sys, urllib.request, re, html

url = sys.argv[1]
req = urllib.request.Request(url, headers={
    'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36',
    'Accept': 'text/html,application/xhtml+xml',
    'Accept-Language': 'en-US,en;q=0.9',
})
data = urllib.request.urlopen(req, timeout=60).read()
try:
    t = data.decode('utf-8')
except UnicodeDecodeError:
    t = data.decode('latin-1')
# strip scripts/styles
t = re.sub(r'(?is)<(script|style).*?</\1>', ' ', t)
t = re.sub(r'(?s)<[^>]+>', '\n', t)
t = html.unescape(t)
t = re.sub(r'\n\s*\n+', '\n', t)
out = '\n'.join(l.strip() for l in t.splitlines() if l.strip())
print(out[:20000])
