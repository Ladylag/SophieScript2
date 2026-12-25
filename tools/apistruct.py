import re, sys, glob
name = sys.argv[1]
for p in glob.glob(r"C:\WoWScript\apidocs\*.lua"):
    t = open(p, encoding="utf-8").read()
    for m in re.finditer(r'Name = "' + re.escape(name) + r'"', t):
        print(p, "::", t[m.start():m.start() + 1500])
        print("=====")
