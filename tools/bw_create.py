import base64, subprocess, json, sys
path = r'C:\WoWScript\tools\bw_item.json'
raw = open(path, 'rb').read()
b64 = base64.b64encode(raw).decode()
r = subprocess.run([r'C:\Users\ladyl\bin\bw.cmd', 'create', 'item', b64], capture_output=True, text=True)
out = r.stdout.strip()
print('rc', r.returncode)
try:
    d = json.loads(out)
    print('created:', d.get('name'), d.get('id'))
except Exception:
    print(out[:800])
    print(r.stderr[:800])
