#!/usr/bin/env python3
"""Pflege des String Catalogs (Resources/Localizable.xcstrings).

Schlüssel sind die englischen Texte (Quellsprache en), Übersetzung ist Deutsch (de).

  scripts/l10n.py sync              # swift build, neue Texte aus dem Code übernehmen, Lücken melden
  scripts/l10n.py sync --prune      # dazu Einträge entfernen, die im Code nicht mehr vorkommen
  scripts/l10n.py set datei.tsv     # deutsche Werte eintragen: je Zeile  englisch<TAB>deutsch
                                    # (\\n und \\t als Escape; deutsch = <verbatim> → nicht übersetzen)
  scripts/l10n.py check             # Vollständigkeit und Platzhalter prüfen (nach sync bzw. swift build)
  scripts/l10n.py verify-migration <rev>
                                    # Umstellung prüfen: Jeder seit <rev> entfernte deutsche Text
                                    # muss als de-Wert im Katalog stehen – und umgekehrt.

Nur Python-Standardbibliothek. Braucht Xcode (xcrun xcstringstool).
"""

import collections
import glob
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATALOG = os.path.join(ROOT, "Resources", "Localizable.xcstrings")
SOURCES = "Sources/MacCortex"
VERBATIM = "<verbatim>"
STRINGSDATA = os.path.join(ROOT, ".build", "out", "Intermediates.noindex", "MacCortex.build",
                           "Debug", "MacCortex-p.build", "Objects-normal", "*", "*.stringsdata")

# Bereiche, die noch nicht auf englische Schlüssel umgestellt sind (Bezeichnung → Pfade unter
# Sources/MacCortex). Texte, die nur aus diesen Dateien stammen, dürfen noch ohne Deutsch sein.
PENDING: dict[str, list[str]] = {}


# MARK: Katalog

def load():
    with open(CATALOG, encoding="utf-8") as f:
        return json.load(f)


def save(catalog):
    # Gleiches Format wie Xcode: 2 Leerzeichen, sortierte Schlüssel, „ : “ als Trenner.
    text = json.dumps(catalog, ensure_ascii=False, indent=2, sort_keys=True, separators=(",", " : "))
    with open(CATALOG, "w", encoding="utf-8") as f:
        f.write(text + "\n")


def de_value(entry):
    unit = entry.get("localizations", {}).get("de", {}).get("stringUnit")
    return unit["value"] if unit and unit.get("state") == "translated" else None


PLACEHOLDER = re.compile(r"%(?:(\d+)\$)?(lld|llu|ld|lu|d|u|lf|f|@)")


def placeholders(text):
    """Platzhalter-Typen in Reihenfolge der Argumente (Positionsangaben berücksichtigt)."""
    found = []
    for index, match in enumerate(PLACEHOLDER.finditer(text.replace("%%", ""))):
        position = int(match.group(1)) if match.group(1) else index + 1
        found.append((position, match.group(2)))
    return [kind for _, kind in sorted(found)]


def sources_by_key():
    """Schlüssel → Quelldateien (relativ zu Sources/MacCortex), aus den .stringsdata des letzten Builds."""
    result = collections.defaultdict(set)
    prefix = os.path.join(ROOT, SOURCES) + os.sep
    for path in glob.glob(STRINGSDATA):
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        source = data["source"].replace(prefix, "")
        for entry in data.get("tables", {}).get("Localizable", []):
            result[entry["key"]].add(source)
    return result


def pending_stage(sources):
    """Etappe, falls alle Quellen eines Schlüssels noch nicht umgestellt sind."""
    stages = {next((stage for stage, paths in PENDING.items() if any(src.startswith(p) for p in paths)), None)
              for src in sources}
    if not sources or None in stages:
        return None
    return " + ".join(sorted(stages))


def problems(catalog, pending=None):
    """Lücken im Katalog. Mit `pending` (Zähler je Etappe) werden noch offene Etappen nur gezählt."""
    sources = sources_by_key() if pending is not None else {}
    result = []
    for key, entry in sorted(catalog["strings"].items()):
        if entry.get("extractionState") == "stale":
            result.append(f"nicht mehr im Code: {key!r}")
        if entry.get("shouldTranslate") is False:
            continue
        value = de_value(entry)
        if value is None:
            stage = pending_stage(sources.get(key, set())) if pending is not None else None
            if stage:
                pending[stage] += 1
            else:
                result.append(f"ohne Deutsch: {key!r}  ({', '.join(sorted(sources.get(key, []))) or '?'})")
        elif placeholders(value) != placeholders(key):
            result.append(f"Platzhalter passen nicht: {key!r} → {value!r}")
    return result


# MARK: Befehle

def command_sync(prune):
    subprocess.run(["swift", "build"], cwd=ROOT, check=True)
    files = glob.glob(STRINGSDATA)
    if not files:
        sys.exit(f"Keine .stringsdata gefunden ({STRINGSDATA}).")
    subprocess.run(["xcrun", "xcstringstool", "sync", CATALOG, "--stringsdata", *files], check=True)

    catalog = load()
    if prune:
        stale = [k for k, v in catalog["strings"].items() if v.get("extractionState") == "stale"]
        for key in stale:
            del catalog["strings"][key]
        print(f"{len(stale)} veraltete Einträge entfernt.")
    save(catalog)
    report(catalog)


def command_set(path):
    catalog = load()
    changed = 0
    with open(path, encoding="utf-8") as f:
        for number, line in enumerate(f, 1):
            line = line.rstrip("\n")
            if not line.strip() or line.startswith("#"):
                continue
            if "\t" not in line:
                sys.exit(f"{path}:{number}: kein Tabulator")
            key, value = (unescape(part) for part in line.split("\t", 1))
            entry = catalog["strings"].setdefault(key, {})
            if value == VERBATIM:
                entry["shouldTranslate"] = False
                entry.pop("localizations", None)
            else:
                entry.pop("shouldTranslate", None)
                entry.setdefault("localizations", {})["de"] = {
                    "stringUnit": {"state": "translated", "value": value}
                }
            changed += 1
    save(catalog)
    print(f"{changed} Einträge gesetzt.")
    report(catalog)


def command_check():
    pending = collections.Counter()
    issues = problems(load(), pending)
    for issue in issues:
        print("✗", issue)
    for stage, count in pending.items():
        print(f"· noch nicht umgestellt ({stage}): {count} Texte")
    if issues:
        sys.exit(1)
    print("✓ Katalog vollständig" + (" für die umgestellten Bereiche." if pending else "."))


def report(catalog):
    pending = collections.Counter()
    issues = problems(catalog, pending)
    print(f"{len(catalog['strings'])} Einträge, {len(issues)} offen"
          + (f", {sum(pending.values())} aus noch nicht umgestellten Bereichen." if pending else "."))
    for issue in issues:
        print("  ·", issue)


def unescape(text):
    return text.replace("\\n", "\n").replace("\\t", "\t")


# MARK: Abgleich mit den bisherigen deutschen Texten

SWIFT_STRING = re.compile(r'"((?:[^"\\]|\\.)*)"')
GERMAN_HINT = re.compile(r"[äöüÄÖÜß]|\b(der|die|das|und|nicht|ist|wird|werden|kein|keine|mit|für|von|zu|im|auf)\b", re.I)


def swift_literals(line):
    """String-Literale einer Swift-Zeile, Interpolationen als {}. Kommentare werden übersprungen."""
    code = line.strip()
    if code.startswith("//"):
        return []
    literals = []
    for match in SWIFT_STRING.finditer(code):
        raw = match.group(1)
        if "\\(" in raw:
            raw = replace_interpolations(raw)
        literals.append(decode_escapes(raw))
    return literals


def replace_interpolations(raw):
    result, i = "", 0
    while i < len(raw):
        if raw.startswith("\\(", i):
            depth, j = 1, i + 2
            while j < len(raw) and depth:
                depth += {"(": 1, ")": -1}.get(raw[j], 0)
                j += 1
            result += "{}"
            i = j
        else:
            result += raw[i]
            i += 1
    return result


def decode_escapes(raw):
    raw = re.sub(r"\\u\{([0-9a-fA-F]+)\}", lambda m: chr(int(m.group(1), 16)), raw)
    return raw.replace("\\n", "\n").replace("\\t", "\t").replace('\\"', '"').replace("\\\\", "\\")


def normalized(value):
    return PLACEHOLDER.sub("{}", value.replace("%%", "%"))


def is_text(literal):
    return bool(re.search(r"[A-Za-zÄÖÜäöüß]{2,}", literal))


def command_verify_migration(base):
    diff = subprocess.run(["git", "diff", "-U0", base, "--", SOURCES], cwd=ROOT,
                          capture_output=True, text=True, check=True).stdout
    removed, added = collections.Counter(), collections.Counter()
    for line in diff.splitlines():
        if line.startswith("---") or line.startswith("+++"):
            continue
        if line.startswith("-"):
            removed.update(l for l in swift_literals(line[1:]) if is_text(l))
        elif line.startswith("+"):
            added.update(l for l in swift_literals(line[1:]) if is_text(l))

    # Unverändert gebliebene Literale (verschobener Code, Technisches) zählen nicht.
    old_german = {l for l in removed if l not in added and GERMAN_HINT.search(l)}
    old_other = {l for l in removed if l not in added and not GERMAN_HINT.search(l)}

    catalog = load()
    de_values = {}
    for key, entry in catalog["strings"].items():
        value = de_value(entry)
        if value is not None:
            de_values[normalized(value)] = key

    def matches(old):
        candidates = {old, re.sub(r"(?<![\w.])1(?![\w.])", "{}", old)}
        return any(c in de_values for c in candidates)

    missing = sorted(l for l in old_german if not matches(l))
    unmatched_other = sorted(l for l in old_other if not matches(l))
    old_all = {l for l in removed if l not in added}
    old_candidates = old_all | {re.sub(r"(?<![\w.])1(?![\w.])", "{}", l) for l in old_all}
    new_german = sorted((v, k) for v, k in de_values.items() if v not in old_candidates)

    print(f"Entfernte Texte seit {base}: {len(old_german)} deutsch, {len(old_other)} sonstige.")
    print(f"\n✗ Deutscher Text ohne gleichen de-Wert im Katalog ({len(missing)}):")
    for l in missing:
        print("   ", repr(l))
    print(f"\n? Sonstiger entfernter Text ohne de-Wert ({len(unmatched_other)}) – prüfen, ob Text der Oberfläche:")
    for l in unmatched_other:
        print("   ", repr(l))
    print(f"\n+ de-Werte ohne entfernten Text ({len(new_german)}) – neu oder umgebaut, bitte prüfen:")
    for v, k in new_german:
        print(f"    {v!r}  ←  {k!r}")
    if missing:
        sys.exit(1)


def main(args):
    if not args:
        sys.exit(__doc__)
    command, rest = args[0], args[1:]
    if command == "sync":
        command_sync(prune="--prune" in rest)
    elif command == "set" and len(rest) == 1:
        command_set(rest[0])
    elif command == "check":
        command_check()
    elif command == "verify-migration" and len(rest) == 1:
        command_verify_migration(rest[0])
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main(sys.argv[1:])
