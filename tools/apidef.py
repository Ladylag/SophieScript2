import re, sys
path = sys.argv[1]
want = sys.argv[2:]
t = open(path, encoding='utf-8', errors='ignore').read()
# split into function blocks by "Name = " at Function level
blocks = re.split(r'\n\t\t\{\n\t\t\tName = "', t)
for b in blocks[1:]:
    name = b.split('"', 1)[0]
    if want and name not in want:
        continue
    print('=== ' + name)
    print(b[:1800])
