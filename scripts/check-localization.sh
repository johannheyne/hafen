#!/bin/bash
# Prüft die deutsche Übersetzung gegen die Texte im Code.
#
# Der Swift-Compiler sammelt beim Bauen alle lokalisierbaren Schlüssel (Text("…"), String(localized: "…") usw.).
# Gemeldet werden:
#   - Schlüssel ohne deutsche Übersetzung (erscheinen in der App englisch)
#   - Übersetzungen, deren Schlüssel im Code nicht mehr vorkommt
#   - Übersetzungen mit anderen Platzhaltern als der Schlüssel (%@, %lld …)
# Exit-Code 1, wenn Übersetzungen fehlen oder Platzhalter nicht passen.
set -euo pipefail
cd "$(dirname "$0")/.."

SCRATCH=".build/localization"
OUT="$SCRATCH/stringsdata"
# Nur ein vollständiges Kompilieren erzeugt alle Schlüssel – deshalb jedes Mal in einem frischen Build-Ordner.
rm -rf "$SCRATCH"
mkdir -p "$OUT"
if ! BUILD_LOG="$(swift build --scratch-path "$SCRATCH" --product Hafen \
        -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$PWD/$OUT" 2>&1)"; then
    echo "$BUILD_LOG" | tail -30 >&2
    echo "Fehler: Build fehlgeschlagen." >&2
    exit 2
fi

python3 - "$OUT" Resources/Localization/de.lproj/Localizable.strings <<'PY'
import json, re, subprocess, sys, pathlib

out_dir, strings_file = sys.argv[1], sys.argv[2]
keys = {}
for f in pathlib.Path(out_dir).glob("*.stringsdata"):
    data = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(f)]))
    for entry in data.get("tables", {}).get("Localizable", []):
        keys.setdefault(entry["key"], f"{pathlib.Path(data['source']).name}:{entry['location']['startingLine']}")

translations = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", strings_file]))

spec = re.compile(r"%(?:(\d+)\$)?([-+ 0#]*\d*(?:\.\d+)?(?:hh|h|ll|l|q|z|t|j)?[@dDuUxXoOfeEgGcCsSpaAF])")
def placeholders(s):
    found, pos = [], 0
    for m in spec.finditer(s.replace("%%", "")):
        index = int(m.group(1)) if m.group(1) else (pos := pos + 1)
        found.append((index, m.group(2)))
    return sorted(found)

# Schlüssel ohne Buchstaben (z. B. "%@ %@" oder reine Zahlen/Symbole) brauchen keine Übersetzung.
needs = {k: loc for k, loc in keys.items() if re.search(r"[A-Za-z]{2,}", re.sub(spec, "", k))}
missing = sorted((loc, k) for k, loc in needs.items() if k not in translations)
unused = sorted(k for k in translations if k not in keys)
mismatch = sorted((keys[k], k) for k in translations if k in keys and placeholders(k) != placeholders(translations[k]))

for title, rows in (("Ohne deutsche Übersetzung", [f"{loc}  {k!r}" for loc, k in missing]),
                    ("Platzhalter passen nicht", [f"{loc}  {k!r} → {translations[k]!r}" for loc, k in mismatch]),
                    ("Nicht mehr verwendet", [repr(k) for k in unused])):
    if rows:
        print(f"\n{title} ({len(rows)}):")
        print("\n".join("  " + r for r in rows))
print(f"\n{len(needs)} Schlüssel im Code, {len(translations)} Übersetzungen, "
      f"{len(missing)} fehlen, {len(mismatch)} mit falschen Platzhaltern, {len(unused)} unbenutzt.")
sys.exit(1 if missing or mismatch else 0)
PY
