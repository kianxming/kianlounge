#!/usr/bin/env python3
"""Rename visible product copy. Run with --check to preview paths and counts."""

import argparse
import json
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[1]
TARGETS = ("HermesMobile", "HermesMobileTests", "HermesShareExtension",
           "HermesLiveActivityWidget", "HermesNotificationService")

# Non-display literals allowed to retain the old product word, by role and prefix.
KEEP = {
    "HermesKanbanClient.swift": ("Reclaimed from ", "Run stopped from "),  # Host event reasons
    "HermesSlashCommandTests.swift": ("Hermex's own commands",),  # Assertion diagnostic
    "HermesKanbanClientTests.swift": ("browsing stays local",),  # Assertion diagnostic
    "ResponseSelectionTests.swift": ("No composer to quote",),  # Assertion diagnostic
    "APIClientTTSTests.swift": ("Hello from Hermex.",),  # Speech request and expectation
}

PRODUCT = re.compile(
    r"""[a-zA-Z][\w+.-]*://[^\s<>"']+|www\.[^\s<>"]+|(?:Hermex|HERMEX)-(?:push|screen)\b"""
    r"|(?<![a-zA-Z0-9_$@/])(?:(?P<article>[Aa])(?P<space>[ \t]+))?"
    r"(?P<word>Hermex|HERMEX)(?! 2\.0(?!\w|\.\d)|[a-zA-Z0-9_]|\.[a-zA-Z0-9]|:/)"
    r"(?P<particle>으로|이라고|이라|이나|이랑|이에요|은|을|과|이(?=\s|$|[.,!?]))?"
)
PARTICLES = {"이에요": "예요", "으로": "로", "이라고": "라고", "이라": "라", "이나": "나", "이랑": "랑",
             "은": "는", "을": "를", "과": "와", "이": "가"}


ATTRIBUTION = re.compile(r"Hermex\s+by\b|fork of Hermex|copyright|©", re.I)


def edits(text, language="en"):
    if ("Hermex" not in text and "HERMEX" not in text) or ATTRIBUTION.search(text):
        return
    for match in PRODUCT.finditer(text):
        if match["word"]:
            if match["article"] and language.split("-")[0] == "en":
                yield match.end("article"), match.end("article"), "n"
            yield match.start("word"), match.end(), "OMH" + PARTICLES.get(match["particle"], "")


def rename(text, language="en"):
    return splice(text, edits(text, language))


# Walk parsed objects in source order and patch only their corresponding JSON tokens.
JSON_STRING = re.compile(r'"(?:[^"\\]|\\.)*"')


def catalog(source):
    def unique(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f"catalog key collision at {key!r}")
            result[key] = value
        return result

    document = json.loads(source.removeprefix("\ufeff"), object_pairs_hook=unique)
    tokens = JSON_STRING.finditer(source)
    changes = []

    def string(value, language=None):
        token = next(tokens)
        if language is None:
            return value
        patches = list(edits(value, language))
        if not patches:
            return value
        raw = token[0][1:-1]
        # Preserve escape spelling, even when a product word follows a Unicode escape.
        offsets = [0]
        for unit in re.finditer(r'\\u[dD][89aAbB]..\\u[dD][c-fC-F]..|\\u....|\\.|.', raw):
            offsets.append(unit.end())
        base = token.start() + 1
        changes.extend((base + offsets[i], base + offsets[j], word) for i, j, word in patches)
        return splice(value, patches)

    def walk(obj, path):
        if isinstance(obj, dict):
            seen = set()
            for key, child in obj.items():
                new = string(key, document.get("sourceLanguage", "en") if path == ("strings",) else None)
                if new in seen:
                    raise ValueError(f"catalog key collision at {new!r}")
                seen.add(new)
                walk(child, path + (key,))
        elif isinstance(obj, list):
            for child in obj:
                walk(child, path)
        elif isinstance(obj, str):
            localized = path[:1] == ("strings",) and path[2:3] == ("localizations",)
            if localized and path[-1] == "value" and not ATTRIBUTION.search(path[1]):
                string(obj, path[3])
            else:
                string(obj)

    walk(document, ())
    return splice(source, changes)


def splice(source, changes):
    out = []
    last = 0
    for start, end, replacement in changes:
        out.extend((source[last:start], replacement))
        last = end
    return "".join(out) + source[last:]


PLIST = re.compile(r"<!--.*?-->|<key>(?:CFBundle(?:Display)?Name|NS\w+UsageDescription|"
                   r"CFBundleTypeName|UIApplicationShortcutItem(?:Title|Subtitle))</key>"
                   r"(?:\s|<!--.*?-->)*<string>([^<]*)</string>", re.S)


def plist(source):
    return splice(source, ((m.start(1), m.end(1), rename(m[1]))
                           for m in PLIST.finditer(source) if m[1]))


TOKEN = re.compile(r'//[^\n]*|/\*|#+/|#*"""(?=\r?\n)|#*"|[()]|(?<=[=(,]) */(?=[^\s/*])')
MACHINE = re.compile(
    r"(?:\bcase\s+[\w, ]+\s*=\s*|\b(?:rawValue|forKey|key|category|subsystem|scheme|"
    r"identifier|comment|filename|fileName|tableName)\s*:\s*|"
    r"\b(?:getenv|setenv|unsetenv|UserDefaults|AppStorage|SceneStorage|Logger|OSLog|URL|"
    r"URLComponents|CodingKey|Notification\.Name|accessibilityIdentifier|"
    r"NSSelectorFromString|NSClassFromString)\s*\(\s*|"
    r"\b\w*(?:Key|Identifier|Scheme|Filename|FileName|Category|RawValue|Environment|"
    r"Defaults|URL|Path|Fixture|JSON)\b(?:\s*:\s*[\w?]+)?\s*=\s*|"
    r"\b(?:key|scheme|category|identifier|fixture|json|rawValue|filename|accessibilityIdentifier)\s*=\s*"
    r"|[\w.)]\[\s*|\b(?:logger|log)\.\w+\(\s*)$", re.I)


def swift(source, name):
    changes = []

    def code(pos, nested=False):
        depth = 0
        while token := TOKEN.search(source, pos):
            pos = token.end()
            mark = token[0]
            if mark.startswith("//"):
                continue
            if mark == "/*":
                level = 1
                while level:
                    edge = COMMENT.search(source, pos)
                    if not edge:
                        raise ValueError("unterminated comment")
                    level += 1 if edge[0] == "/*" else -1
                    pos = edge.end()
            elif mark.endswith('"'):
                pos = literal(token.start(), mark)
            elif mark.endswith("/"):
                hashes = mark.strip()[:-1]
                end = re.search(r"(?<!\\)/" + hashes, source[pos:])
                if end and (hashes or "\n" not in source[pos:pos + end.start()]):
                    pos += end.end()
            elif mark == "(":
                depth += 1
            elif nested and not depth:
                return pos
            else:
                depth -= 1
        if nested:
            raise ValueError("unterminated interpolation")
        return len(source)

    def literal(start, opening):
        first_change = len(changes)
        hashes = opening.rstrip('"')
        closer = opening[::-1]
        escape = "\\" + hashes
        boundary = re.compile(re.escape(closer) + "|" + re.escape(escape))
        pos = part = start + len(opening)
        parts = []
        while match := boundary.search(source, pos):
            pos = match.end()
            if match[0] == closer:
                parts.append((part, match.start()))
                break
            if source.startswith("(", pos):
                parts.append((part, match.start()))
                pos = part = code(pos + 1, True)
            else:
                pos += 1
        else:
            raise ValueError("unterminated string")
        body = source[start + len(opening):match.start()]
        if "Hermex" not in body and "HERMEX" not in body:
            return pos
        before = source[max(0, start-250):start].rstrip()
        after = source[pos:].lstrip()
        if ((name == "APIClientMemoryEndpointTests.swift" and "Hermex builds in Swift" in body) or  # Sample memory
                body.lstrip().startswith(KEEP.get(name, ())) or
                body.lstrip().startswith(("{", '[{', '["')) or
                ATTRIBUTION.search(body) or
                re.search(r"\b(?:UserDefaults|defaults|environment)\b[^\n;]*$", before) or
                (re.search(r"\.string\(\s*$", before) and
                 not re.search(r'\["note"\]\s*=\s*\.string\(\s*$', before)) or
                MACHINE.search(before) or
                (after.startswith(":") and before.endswith(("[", ","))) or
                re.fullmatch(r"(?:Hermex|HERMEX)(?: [\w-]+)*\.[a-zA-Z0-9]{1,6}", body)):
            del changes[first_change:]
            return pos
        for left, right in parts:
            segment = source[left:right]
            if "Hermex" in segment or "HERMEX" in segment:
                # An escaped newline or tab is a word boundary in the displayed text.
                visible = re.sub(re.escape(escape) + "[nrt]", lambda m: " " * len(m[0]), segment)
                changes.extend((left + i, left + j, word) for i, j, word in edits(visible))
        return pos

    code(0)
    return splice(source, sorted(changes))


COMMENT = re.compile(r"/\*|\*/")


def plan(root):
    for target in TARGETS:
        for path in sorted((root / target).rglob("*")):
            if path.suffix not in (".swift", ".xcstrings") and path.name != "Info.plist":
                continue
            if any(re.search(r"fixtures?|third[-_ ]?party|notices?|licenses?|^vendor$|\.bundle$",
                             part, re.I) for part in path.relative_to(root).parts):
                continue
            if path.is_symlink() or not path.is_file():
                continue
            data = path.read_bytes()
            if b"Hermex" not in data and b"HERMEX" not in data and path.suffix != ".xcstrings":
                continue
            try:
                source = data.decode("utf-8")
                if path.suffix == ".swift":
                    result = swift(source, path.name)
                elif path.suffix == ".xcstrings":
                    result = catalog(source)
                else:
                    result = plist(source)
            except ValueError as error:
                raise ValueError(f"{path.relative_to(root)}: {error}") from error
            if result != source:
                yield path, data, result.encode("utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    try:
        pending = list(plan(ROOT))
        for path, original, result in pending:
            print(path.relative_to(ROOT).as_posix(), result.count(b"OMH") - original.count(b"OMH"))
            if not args.check:
                if path.read_bytes() != original:
                    raise ValueError(f"{path.relative_to(ROOT)} changed during scan")
                path.write_bytes(result)
        return int(args.check and bool(pending))
    except (ValueError, OSError) as error:
        print(error, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
