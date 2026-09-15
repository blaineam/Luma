#!/usr/bin/env python3
"""Seed both string catalogs with every key the compiler actually emits.

`levi translate` only fills gaps in keys a catalog already has, so a key
that was never added is invisible to it — it reports "everything already
current" while the UI ships English. This closes that gap: build, harvest
the compiler's own keys from *.stringsdata, and add the missing ones as
bare (untranslated) entries. Then `levi translate Luma` can see them.

The Photos extension is the half that is easy to forget. `String(localized:)`
resolves against Bundle.main, which inside an app extension is the .appex —
so LumaCore's strings need to be in the EXTENSION's catalog too, or the
whole editor is English there no matter how complete the app's catalog is.
Most of its keys are the same English as the app's, so they are copied
across with their translations rather than paid for twice — and then the
app's WHOLE catalog is copied in, not just the harvested keys. The
extension compiles the same LumaCore sources, so the app's key set is a
superset of anything the extension can display; an unused entry costs a
few bytes, whereas a missing one ships English to someone who chose
another language. `levi audit` over-reports here anyway, since it counts
MillerKit's package-owned strings and App Intents code that never runs
inside the extension.

Usage: python3 Scripts/sync-string-catalogs.py <DerivedDataPath>
"""
import json
import sys
import glob
import collections
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
TARGETS = {
    "Luma.build": REPO / "Luma" / "Localizable.xcstrings",
    "LumaPhotoEditing.build": REPO / "LumaPhotoEditing" / "Localizable.xcstrings",
}


def harvest(derived_data: str, marker: str) -> set[str]:
    """Every Localizable key the compiler emitted for one target."""
    keys: set[str] = set()
    pattern = f"{derived_data}/**/*.stringsdata"
    for path in glob.glob(pattern, recursive=True):
        if marker not in path or "MillerKit" in path:
            continue
        try:
            data = json.load(open(path))
        except Exception:
            continue
        # The schema is a dict in some Xcode versions and a list of
        # {key, comment, location} in others. Handle both rather than
        # silently harvesting nothing, which reads exactly like success.
        for table_name, table in data.get("tables", {}).items():
            if table_name != "Localizable":
                continue
            if isinstance(table, dict):
                keys.update(table.keys())
            elif isinstance(table, list):
                for entry in table:
                    if isinstance(entry, dict) and (entry.get("key") or entry.get("Key")):
                        keys.add(entry.get("key") or entry.get("Key"))
                    elif isinstance(entry, str):
                        keys.add(entry)
    return keys


def main() -> int:
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    derived_data = sys.argv[1]

    app_catalog = json.load(open(TARGETS["Luma.build"]))
    app_strings = app_catalog.get("strings", {})

    total_added = 0
    for marker, catalog_path in TARGETS.items():
        keys = harvest(derived_data, marker)
        if not keys:
            print(f"!! {catalog_path.name} ({marker}): harvested nothing — "
                  f"build first, and check the stringsdata schema")
            return 1

        catalog = json.load(open(catalog_path))
        strings = catalog.setdefault("strings", {})
        added = borrowed = 0
        for key in keys:
            if key in strings:
                continue
            # The extension shares LumaCore's source, so the app's
            # translation of the same English is the same translation.
            if catalog_path != TARGETS["Luma.build"] and key in app_strings:
                strings[key] = json.loads(json.dumps(app_strings[key]))
                borrowed += 1
            else:
                strings[key] = {}
            added += 1

        catalog["strings"] = dict(sorted(strings.items()))
        catalog.setdefault("sourceLanguage", "en")
        catalog.setdefault("version", "1.0")
        with open(catalog_path, "w") as handle:
            json.dump(catalog, handle, ensure_ascii=False, indent=2, sort_keys=True)
            handle.write("\n")

        total_added += added
        note = f", {borrowed} borrowed from the app" if borrowed else ""
        print(f"{catalog_path.name}: {len(keys)} compiler keys, "
              f"{added} added{note}, {len(catalog['strings'])} total")

    print(f"\n{total_added} new keys. Now: levi translate Luma --surface catalogs --locale big8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
