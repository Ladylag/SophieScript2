import json
rows = []
for l in open(r"C:\WoWScript\tools\reader_status_log.jsonl", encoding="utf-8"):
    if l.strip().endswith("}"):
        try:
            rows.append(json.loads(l))
        except Exception:
            pass
print("rows", len(rows), rows[0]["clock"], rows[-1]["clock"])
prev = None
for r in rows:
    k = (r["pid"], r["hp"] > 0, r["foreground"], r["enabled"], r["inCombat"], r["mask"] > 0)
    if k != prev:
        print(r["clock"], "pid", r["pid"], "hp", r["hp"], "fg", int(r["foreground"]),
              "en", r["enabled"], "combat", r["inCombat"], "mask", r["mask"],
              "presses", r["presses"], "chosen", (r["chosen"] or {}).get("name"))
        prev = k
