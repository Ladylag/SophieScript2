"""Find the text beacon ('SS2|...') in Wow.exe memory and print hits."""
import sys
sys.path.insert(0, r"C:\WoWScript\SophieScript2Reader")
import ss2reader as r

m = r.WowMem()
needles = [b"SS2|"]
for nd in needles:
    hits = m.find(nd, max_hits=200)
    print(nd, len(hits), "hits")
    for h in hits[:40]:
        b = m.read(h - 8, 96)
        print(f"  {h:#x}", b[:64])
