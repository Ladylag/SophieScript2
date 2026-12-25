import re, sys
path, pat = sys.argv[1], sys.argv[2]
w = int(sys.argv[3]) if len(sys.argv) > 3 else 300
t = open(path, encoding='utf-8', errors='ignore').read()
n = 0
for m in re.finditer(pat, t):
    print('...', t[max(0, m.start()-w):m.start()+w].replace('\n', ' ')[:2*w])
    print('====')
    n += 1
    if n > 40: break
print('total matches:', n)
