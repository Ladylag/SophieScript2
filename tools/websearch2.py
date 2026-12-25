import itertools, sys, json
from ddgs import DDGS
q = sys.argv[1]
for r in itertools.islice(DDGS().text(q, max_results=8), 8):
    print(json.dumps(r)[:800])
