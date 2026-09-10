#!/usr/bin/env python3
"""convert_layout.py — retype text in the other keyboard layout.

Reads the text to convert from stdin and writes the result to stdout, which is
what the macOS Shortcuts "Run Shell Script" action needs.  It picks the
direction itself by looking at which alphabet the text is in.

    layout-switch                       stdin -> stdout (the Shortcuts path)
    layout-switch "ghbdtn"              convert an argument instead
    layout-switch --clipboard           read the clipboard, write it back
    layout-switch --direction cyr2eng   force a direction instead of guessing
    layout-switch --selftest -v         check the installed map
    layout-switch --map PATH            use a map other than the installed one

The map itself comes from generate_map.swift; run that first.
"""
import argparse
import json
import os
import subprocess
import sys
import unicodedata

DEFAULT_MAPS = (
    os.path.expanduser("~/.cache/layout_mappings.json"),
    os.path.join(os.path.dirname(os.path.abspath(__file__)), "layout_mappings.json"),
)


def load_map(path=None):
    """Return (eng_to_cyr, cyr_to_eng, one_way, path_used).

    `one_way_cyr` lists Cyrillic characters that translate to Latin but not
    back: the Option-layer letters (є і ї щ ё ґ) whose Latin keys are already
    spoken for by a base-layer letter.  `one_way_eng` is the same in the other
    direction: the Option-layer Latin characters (∑ « ˆ è ...) that stand in for
    Cyrillic letters reachable from a plain key.  Text containing either is by
    design not reversible.
    """
    candidates = [path] if path else list(DEFAULT_MAPS)
    for candidate in candidates:
        candidate = os.path.expanduser(candidate)
        if not os.path.exists(candidate):
            continue
        with open(candidate, encoding="utf-8") as fh:
            data = json.load(fh)
        eng_to_cyr = data.get("engToCyr", {})
        cyr_to_eng = data.get("cyrToEng", {})
        if not eng_to_cyr or not cyr_to_eng:
            raise ValueError(f"{candidate}: map is missing engToCyr/cyrToEng entries")
        one_way_cyr = set(data.get("oneWayCyrToEng", []))
        one_way_eng = set(data.get("oneWayEngToCyr", []))
        return eng_to_cyr, cyr_to_eng, one_way_cyr, one_way_eng, candidate
    raise FileNotFoundError(
        "No layout map found. Looked in:\n  "
        + "\n  ".join(os.path.expanduser(c) for c in candidates)
        + "\nGenerate one with: layout-genmap  (or: swift src/generate_map.swift)"
    )


def _apply(text, table):
    """Walk `text`, translating the longest run that the table knows.

    Most keys are one character, but a dead key composed into the next letter
    can be several code points (J followed by a combining acute), and Option-layer
    keys can expand to two Cyrillic letters (è -> ъе). Normalising to NFC first
    means composed input matches however the app happens to encode it.
    """
    text = unicodedata.normalize("NFC", text)
    longest = max((len(key) for key in table), default=1)
    out = []
    matched = 0
    i = 0
    while i < len(text):
        for size in range(min(longest, len(text) - i), 0, -1):
            chunk = text[i:i + size]
            if chunk in table:
                out.append(table[chunk])
                matched += size
                i += size
                break
        else:
            out.append(text[i])
            i += 1
    return "".join(out), matched


def score(text, table):
    """How much of `text` this table knows how to translate."""
    return _apply(text, table)[1]


def detect_direction(text, eng_to_cyr, cyr_to_eng):
    eng_score = score(text, eng_to_cyr)
    cyr_score = score(text, cyr_to_eng)
    # Ties (e.g. digits and punctuation only) fall back to eng2cyr.
    return ("cyr2eng" if cyr_score > eng_score else "eng2cyr"), eng_score, cyr_score


def convert(text, table):
    return _apply(text, table)[0]


def read_clipboard():
    return subprocess.run(["pbpaste"], capture_output=True, text=True, check=True).stdout


def write_clipboard(text):
    subprocess.run(["pbcopy"], input=text, text=True, check=True)


def selftest(eng_to_cyr, cyr_to_eng, one_way_cyr, one_way_eng, verbose=False):
    """Check the map's bijective core, both one-way sets, and sample text."""
    failures = []

    # 1. Plain-layer pairs must come back unchanged.
    for eng, cyr in sorted(eng_to_cyr.items()):
        if eng in one_way_eng:
            continue
        back = cyr_to_eng.get(cyr)
        if back != eng:
            failures.append(f"round-trip {eng!r} -> {cyr!r} -> {back!r}")

    # 2. One-way entries translate out, but are not expected to survive a
    #    round-trip: their Cyrillic letter is reached from a plain key instead.
    for cyr in sorted(one_way_cyr):
        latin = cyr_to_eng.get(cyr)
        if latin is None:
            failures.append(f"one-way {cyr!r} missing from cyrToEng")
        elif eng_to_cyr.get(latin) == cyr:
            failures.append(f"one-way {cyr!r} -> {latin!r} is reversible; drop it from oneWayCyrToEng")
    for eng in sorted(one_way_eng):
        cyr = eng_to_cyr.get(eng)
        if cyr is None:
            failures.append(f"one-way {eng!r} missing from engToCyr")
        elif cyr_to_eng.get(cyr) == eng:
            failures.append(f"one-way {eng!r} -> {cyr!r} is reversible; drop it from oneWayEngToCyr")

    # 3. Sample text, with the expected output spelled out.  The Option-layer
    #    cases are what you get by typing the Cyrillic layout's Option chords
    #    while the Latin layout is active.
    samples = [
        ("ghbdtn", "eng2cyr", "гчбдтн"),
        ("Hello, World!", "eng2cyr", "Челло, Шорлд!"),
        ("Привіт, світе!", "cyr2eng", "Privit, svite!"),
        ("Єдиний щит", "cyr2eng", "|dinij wit"),
        ("123 !@#", "eng2cyr", "123 !@#"),
        ("", "eng2cyr", ""),
        # Option layer: Option+w, Option+backslash, Option+y, Option+i
        ("pi∑alka", "eng2cyr", "пищалка"),
        ("pro«kt", "eng2cyr", "проєкт"),
        ("pˆr'¥na", "eng2cyr", "пір'їна"),
        # dead key composed into the next letter: Option+` then e
        ("obèdinenie", "eng2cyr", "объединение"),
        # and the Option+Shift forms of the same keys
        ("Pi„alka", "eng2cyr", "ПиЩалка"),
        ("PRO»KT", "eng2cyr", "ПРОЄКТ"),
        ("pÁrÁna", "eng2cyr", "пЇрЇна"),
        ("ObÈdinenie", "eng2cyr", "ОбъЕдинение"),
    ]
    for text, want_direction, want in samples:
        direction, eng_score, cyr_score = detect_direction(text, eng_to_cyr, cyr_to_eng)
        got = convert(text, eng_to_cyr if direction == "eng2cyr" else cyr_to_eng)
        ok = direction == want_direction and got == want
        if direction != want_direction:
            failures.append(f"sample {text!r}: direction {direction}, expected {want_direction}")
        elif got != want:
            failures.append(f"sample {text!r} -> {got!r}, expected {want!r}")
        if verbose:
            print(f"  {'ok ' if ok else 'FAIL'} {text!r:18} {direction:8} (eng={eng_score} cyr={cyr_score}) -> {got!r}")

    if failures:
        print(f"selftest: {len(failures)} failure(s)")
        for failure in failures[:20]:
            print(f"  {failure}")
        return 1
    print(
        f"selftest: ok ({len(eng_to_cyr)} eng->cyr incl. {len(one_way_eng)} one-way, "
        f"{len(cyr_to_eng)} cyr->eng incl. {len(one_way_cyr)} one-way, {len(samples)} samples)"
    )
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description="Re-type selected text in the other keyboard layout.")
    parser.add_argument("text", nargs="*", help="text to convert (default: read stdin)")
    parser.add_argument("--map", dest="map_path", help="path to layout_mappings.json")
    parser.add_argument("--direction", choices=["auto", "eng2cyr", "cyr2eng"], default="auto")
    parser.add_argument("--clipboard", action="store_true", help="read from and write back to the clipboard")
    parser.add_argument("--selftest", action="store_true", help="run round-trip checks and exit")
    parser.add_argument("-v", "--verbose", action="store_true", help="print diagnostics to stderr")
    args = parser.parse_args(argv)

    try:
        eng_to_cyr, cyr_to_eng, one_way_cyr, one_way_eng, map_path = load_map(args.map_path)
    except (OSError, ValueError) as exc:
        print(exc, file=sys.stderr)
        return 2

    if args.verbose:
        print(f"map: {map_path}", file=sys.stderr)

    if args.selftest:
        return selftest(eng_to_cyr, cyr_to_eng, one_way_cyr, one_way_eng, verbose=args.verbose)

    if args.clipboard:
        text = read_clipboard()
    elif args.text:
        text = " ".join(args.text)
    else:
        text = sys.stdin.read()

    direction = args.direction
    if direction == "auto":
        direction, eng_score, cyr_score = detect_direction(text, eng_to_cyr, cyr_to_eng)
        if args.verbose:
            print(f"direction: {direction} (eng={eng_score} cyr={cyr_score})", file=sys.stderr)

    result = convert(text, eng_to_cyr if direction == "eng2cyr" else cyr_to_eng)

    if args.clipboard:
        write_clipboard(result)
        if args.verbose:
            print("clipboard updated", file=sys.stderr)
    else:
        sys.stdout.write(result)
        # Only prettify for a human at a terminal: when the output is piped or
        # consumed by Shortcuts it must be byte-for-byte the converted text, or
        # replacing a selection would append a stray line break.
        if sys.stdout.isatty() and not result.endswith("\n"):
            sys.stdout.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
