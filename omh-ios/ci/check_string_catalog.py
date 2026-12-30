#!/usr/bin/env python3
"""Check Localizable and OMH catalogs against compiler-extracted UI strings.

The app, Live Activity widget, and Notification Service Extension build with
SWIFT_EMIT_LOC_STRINGS=YES, so every Swift compile already writes a `.stringsdata`
file listing the localizable keys that source file uses. This reads those files
from an existing build and checks for missing, unused and duplicate keys.
LocalizationCatalogTests checks Localizable translations. Here we also check
Korean translations and format arguments for OMH.

PR CI runs it after the build; locally:

    python3 ci/check_string_catalog.py --derived-data <DerivedData path>
"""

import argparse
from collections import Counter
import json
import os
from pathlib import Path
import re
import sys

REPO = Path(__file__).resolve().parent.parent
CATALOG = REPO / "HermesMobile" / "Resources" / "Localizable.xcstrings"
TABLE = "Localizable"
# Targets that bundle Localizable.xcstrings. The share extension bundles no catalog
# and uses English literals (docs/agents/i18n.md), so its keys are not checked.
TARGETS = ("HermesMobile", "HermesLiveActivityWidget", "HermesNotificationService")


def omh_source(source):
    path = "/" + source.as_posix()
    return ("/Features/OMH/" in path or source.match("Models/OMH*.swift")
            or source.match("Networking/Hermes/HermesOMH*.swift"))


def omh_literal_pattern(text, start):
    parts = []
    depth = 0
    quoted = False
    i = start
    while i < len(text) and text[i] != "\n":
        char = text[i]
        i += 1
        if depth:
            if char == "\\":
                i += 1
            elif char == '"':
                quoted = not quoted
            elif not quoted and char == "(":
                depth += 1
            elif not quoted and char == ")":
                depth -= 1
        elif char == '"':
            return re.compile("".join(parts))
        elif char == "\\" and i < len(text):
            if text[i] == "(":
                depth = 1
                parts.append(FORMAT_ARGUMENT)
            else:
                parts.append(re.escape({"n": "\n", "t": "\t", "r": "\r"}.get(text[i], text[i])))
            i += 1
        else:
            parts.append(re.escape(char))


def omh_wrappers(source):
    text = source.read_text(encoding="utf-8")
    wrappers = {}
    for match in re.finditer(r'\bString\s*\(\s*omh\s*:\s*"', text):
        pattern = omh_literal_pattern(text, match.end())
        if pattern is not None:
            line = text.count("\n", 0, match.end()) + 1
            wrappers.setdefault(line, []).append(pattern)
    return wrappers


def extracted_keys(derived_data, configuration):
    """Map each table's keys to {(source path, line): {targets}}."""
    build = Path(derived_data) / "Build" / "Intermediates.noindex" / "HermesMobile.build" / configuration
    keys = {TABLE: {}, "OMH": {}}
    for target in TARGETS:
        # One file per source per architecture; the set collapses the duplicates.
        files = sorted(build.glob(f"{target}.build/Objects-normal/*/*.stringsdata"))
        if not files:
            sys.exit(
                f"error: no .stringsdata files for {target} under {build}.\n"
                "Build the HermesMobile scheme into this DerivedData first, or pass the matching "
                "--configuration (for example Release-iphonesimulator)."
            )
        for path in files:
            data = json.loads(path.read_text())
            source = Path(data.get("source", ""))
            # A source deleted since that build leaves its stale .stringsdata behind locally.
            if source.is_absolute() and not source.exists():
                continue
            tables = data.get("tables", {})
            is_omh = omh_source(source)
            # A LocalizationValue literal can be extracted into the default table.
            wrappers = {}
            if not is_omh and tables.get(TABLE) and source.is_file():
                wrappers = omh_wrappers(source)
            for table in keys:
                for entry in tables.get(table, []):
                    line = entry.get("location", {}).get("startingLine", 0)
                    key = entry["key"]
                    wrapped = any(pattern.fullmatch(key) for pattern in wrappers.get(line, []))
                    destination = "OMH" if is_omh or wrapped else table
                    uses = keys[destination].setdefault(key, {})
                    uses.setdefault((display_path(source), line), set()).add(target)
    return keys


def display_path(source):
    try:
        return source.relative_to(REPO).as_posix()
    except ValueError:
        return source.as_posix()


def main():
    parser = argparse.ArgumentParser(
        description="Check Localizable and OMH catalogs against extracted UI strings.",
        epilog="example: python3 ci/check_string_catalog.py --derived-data DerivedData",
    )
    parser.add_argument("--derived-data", required=True, help="DerivedData path of a finished HermesMobile build")
    parser.add_argument("--configuration", default="Debug-iphonesimulator", help="build products directory name (default: %(default)s)")
    parser.add_argument("--catalog", type=Path, default=CATALOG, help="catalog to check against (default: the repo's Localizable.xcstrings)")
    args = parser.parse_args()

    keys = extracted_keys(args.derived_data, args.configuration)
    valid = check_catalog(args.catalog, keys[TABLE], TABLE)
    omh = args.catalog.with_name("OMH.xcstrings")
    if omh.exists():
        valid = check_catalog(omh, keys["OMH"], "OMH") and valid
    elif keys["OMH"]:
        print(f"Missing OMH.xcstrings at {omh}.")
        report_missing(sorted(keys["OMH"]), keys["OMH"], "OMH")
        return 1
    return 0 if valid else 1


def check_catalog(path, keys, table):
    # Lists of pairs instead of objects: a dict would hide a key's second copy.
    text = path.read_text(encoding="utf-8")
    catalog = dict(json.loads(text, object_pairs_hook=list))["strings"]
    known = Counter(key for key, _ in catalog)
    missing = sorted(keys.keys() - known.keys())
    unused = sorted(known.keys() - keys.keys())
    doubled = sorted(key for key, copies in known.items() if copies > 1)
    if missing:
        report_missing(missing, keys, table)
    if unused:
        report(unused, "that no target uses. Delete these entries", table)
    if doubled:
        report(doubled, "twice. Delete one copy of each", table)
    if table == "OMH" and not check_omh_translations(json.loads(text)):
        return False
    if missing or unused or doubled:
        return False
    print(f"{table}.xcstrings matches all {len(keys)} extracted keys from {', '.join(TARGETS)}.")
    return True


FORMAT_ARGUMENT = r"%(?:(\d+)\$)?([-+ #0']*(?:\d+|\*)?(?:\.(?:\d+|\*))?(?:hh|ll|[hljztLq])?[@diuoxXfFeEgGaAcCsSp])"
FORMAT = re.compile("%%|" + FORMAT_ARGUMENT)


def format_arguments(value):
    arguments = []
    for match in FORMAT.finditer(value):
        position, specifier = match.groups()
        if specifier:
            arguments.append((int(position) if position else len(arguments) + 1, specifier))
    return sorted(arguments)


def check_omh_translations(catalog):
    valid = catalog.get("sourceLanguage") == "en"
    if not valid:
        print("OMH.xcstrings must have English (en) as its source language.")
    for key, entry in catalog["strings"].items():
        localizations = entry.get("localizations", {})
        english = localizations.get("en", {})
        source = english.get("stringUnit", {}).get("value", key)
        english_plurals = english.get("variations", {}).get("plural", {})
        korean = localizations.get("ko", {})
        plurals = korean.get("variations", {}).get("plural")
        if english_plurals or plurals is not None:
            variants = {"other": {}, **(plurals or {})}
        else:
            variants = {"": korean}
        for category, variant in variants.items():
            unit = variant.get("stringUnit", {})
            value = unit.get("value")
            original = english_plurals.get(category, {}).get("stringUnit", {}).get("value", source)
            label = f"OMH.xcstrings {json.dumps(key, ensure_ascii=False)} ko"
            if category:
                label += f".plural.{category}"
            if unit.get("state") != "translated" or not isinstance(value, str) or not value.strip():
                print(f"{label} needs a translated Korean value.")
                valid = False
            elif format_arguments(value) != format_arguments(original):
                print(f"{label} has format specifiers that differ from the English source.")
                valid = False
    return valid


def report(keys, problem, table):
    print(f"HermesMobile/Resources/{table}.xcstrings lists {len(keys)} key(s) {problem}:\n")
    for key in keys:
        print(f"  {json.dumps(key, ensure_ascii=False)}")
    print()


def report_missing(missing, keys, table):
    annotate = os.environ.get("GITHUB_ACTIONS") == "true"
    print(f"{len(missing)} UI string(s) are missing from HermesMobile/Resources/{table}.xcstrings:\n")
    for key in missing:
        quoted = json.dumps(key, ensure_ascii=False)
        print(f"  {quoted}")
        for (source, line), targets in sorted(keys[key].items()):
            print(f"    {source}:{line}  [{', '.join(sorted(targets))}]")
            if annotate:
                # Workflow commands treat % as an escape; keys like "%@ of %@" need %25.
                message = f"Missing from {table}.xcstrings: {quoted}".replace("%", "%25")
                print(f"::error file={source},line={line}::{message}")
    if table == "OMH":
        print("\nAdd each key to OMH.xcstrings with a translated Korean value.\n")
        return
    print(
        "\nEach key would ship English-only. Fix one of two ways:\n"
        "  - UI copy: add the key to Localizable.xcstrings with a translation for every shipped\n"
        "    language (\"state\" : \"needs_review\"); follow docs/agents/i18n.md > Editing the catalog.\n"
        "  - Debug-only copy (#if DEBUG): stop extraction with Text(verbatim:) or a plain String.\n"
        "Placeholder- or symbol-only keys belong in the catalog with \"shouldTranslate\" : false.\n"
    )


if __name__ == "__main__":
    sys.exit(main())
