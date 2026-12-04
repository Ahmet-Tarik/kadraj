# Koddaki tüm L("...") anahtarlarını listeler: python3 scripts/extract-keys.py
import re, glob, json
keys = set()
for f in glob.glob("Sources/Kadraj/*.swift"):
    for m in re.finditer(r'\bL\("((?:[^"\\]|\\.)*)"', open(f).read()):
        keys.add(m.group(1).encode().decode("unicode_escape").encode("latin-1").decode("utf-8"))
print(json.dumps(sorted(keys), ensure_ascii=False, indent=0))
