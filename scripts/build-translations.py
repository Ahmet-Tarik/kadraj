#!/usr/bin/env python3
"""Çeviri tablolarından Resources/Localization/<dil>.json üretir ve denetler.

Kullanım: python3 scripts/build-translations.py   (proje kökünden)

Denetimler (biri bile başarısızsa dosya yazılmaz, çıkış kodu 1):
- Koddaki her L("...") anahtarının her dilde çevirisi var.
- Tabloda kodda olmayan (artık kullanılmayan) anahtar yok.
- {0}, {1}… yer tutucuları çeviride aynen var.
- Kısayol işaretleri ((V), ⌘P, ⇧⌘Z, Esc…) çeviride korunmuş.
- Boş çeviri yok, aynı anahtar iki kez yok.
"""
import json, re, subprocess, sys, pathlib, importlib.util

ROOT = pathlib.Path(__file__).resolve().parent.parent
LANGS = ["en", "zh-Hans", "hi", "es", "fr", "ar", "bn", "pt", "ru", "ja"]

rows = []
for part in sorted((ROOT / "scripts/translations").glob("part*.py")):
    spec = importlib.util.spec_from_file_location(part.stem, part)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    rows += mod.ROWS

errors = []
code_keys = set(json.loads(subprocess.check_output([sys.executable, str(ROOT / "scripts/extract-keys.py")], cwd=ROOT)))
table_keys = [r[0] for r in rows]

dupes = {k for k in table_keys if table_keys.count(k) > 1}
if dupes: errors.append(f"iki kez geçen anahtar: {sorted(dupes)}")
for k in sorted(code_keys - set(table_keys)): errors.append(f"çevirisi yok: {k!r}")
for k in sorted(set(table_keys) - code_keys): errors.append(f"kodda kullanılmıyor: {k!r}")

shortcut_marks = re.compile(r"\([A-Z]\)|[⌘⇧⌥⌃⌫]+[A-Z]?|Esc|Tab")
for row in rows:
    if len(row) != 1 + len(LANGS):
        errors.append(f"sütun sayısı yanlış ({len(row)}): {row[0]!r}"); continue
    key = row[0]
    placeholders = sorted(re.findall(r"\{\d+\}", key))
    marks = sorted(shortcut_marks.findall(key))
    for lang, text in zip(LANGS, row[1:]):
        if not text.strip(): errors.append(f"[{lang}] boş: {key!r}")
        if sorted(re.findall(r"\{\d+\}", text)) != placeholders:
            errors.append(f"[{lang}] yer tutucu farklı: {key!r} → {text!r}")
        # Fransızca "Échap" Esc'in yerel adıdır; kabul edilir.
        got = sorted(m for m in shortcut_marks.findall(text))
        want = [m for m in marks if not (lang == "fr" and m == "Esc")]
        if any(m not in got for m in want):
            errors.append(f"[{lang}] kısayol işareti kayıp: {key!r} → {text!r}")

if errors:
    print("\n".join(errors)); print(f"\n{len(errors)} sorun"); sys.exit(1)

out = ROOT / "Resources/Localization"
out.mkdir(parents=True, exist_ok=True)
for i, lang in enumerate(LANGS):
    table = {r[0]: r[1 + i] for r in rows}
    (out / f"{lang}.json").write_text(json.dumps(table, ensure_ascii=False, indent=1, sort_keys=True) + "\n")
print(f"Tamam: {len(rows)} anahtar × {len(LANGS)} dil → {out}")
