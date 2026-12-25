import itertools, sys
from ddgs import DDGS
qs = sys.argv[1:]
for q in qs:
    print('==', q)
    try:
        for r in itertools.islice(DDGS().text(q, max_results=6), 6):
            print(' -', r.get('title'), '|', r.get('href'))
            print('   ', (r.get('body') or '')[:300])
    except Exception as e:
        print('ERR', e)
