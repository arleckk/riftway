#!/usr/bin/env python3
"""Riftway's translations.

The text in the code is the key: Spanish in the app (Localizable.strings),
English in RiftwayCore (Core.strings). app/Localization/<language>.lproj has
the other language of each.

    scripts/strings.py check          every text in the code has its translation,
                                      with the same %@ and %lld, and none is left over
    scripts/strings.py install DIR    writes the .lproj folders into DIR
                                      (Contents/Resources), the source languages included
"""
import glob
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FOLDER = os.path.join(ROOT, "app", "Localization")
# Table: (the language the code is written in, the one it is translated to, its sources)
TABLES = {"Localizable": ("es", "en", "RiftwayApp"), "Core": ("en", "es", "RiftwayCore")}
SPECIFIER = re.compile(r"%(?:(\d+)\$)?(@|lld|ld|d|lf|f|%)")


def read(path):
    out = subprocess.run(["/usr/bin/plutil", "-convert", "json", "-o", "-", path], capture_output=True, text=True)
    if out.returncode:
        sys.exit(f"{path}: {out.stdout or out.stderr}")
    text = open(path, encoding="utf-8").read()
    keys = re.findall(r'^"((?:[^"\\]|\\.)*)" = ', text, re.M)
    for key in {k for k in keys if keys.count(k) > 1}:
        sys.exit(f"{path}: {key} is there twice")
    return json.loads(out.stdout)


def write(path, strings):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    subprocess.run(["/usr/bin/plutil", "-convert", "binary1", "-o", path, "-"], input=json.dumps(strings), text=True, check=True)


def specifiers(text):
    """What each argument is, by position: translations may reorder them."""
    found, position = {}, 0
    for index, kind in SPECIFIER.findall(text):
        if kind == "%":
            continue
        position += 1
        found[int(index or position)] = kind
    return found


def in_code():
    """The compiler's own list of localizable texts, by target."""
    build, data = os.path.join(ROOT, ".build", "strings"), os.path.join(ROOT, ".build", "strings", "data")
    os.makedirs(data, exist_ok=True)
    flags = ["-emit-localized-strings", "-emit-localized-strings-path", data]
    out = subprocess.run(["swift", "build", "--package-path", ROOT, "--scratch-path", build, "--target", "RiftwayApp"]
                         + [x for flag in flags for x in ("-Xswiftc", flag)], capture_output=True, text=True)
    if out.returncode:
        sys.exit(out.stdout + out.stderr)
    keys = {target: {} for _, _, target in TABLES.values()}
    # The compiler names each list after its file: two of the same name overwrite each other.
    names = [os.path.basename(path) for target in keys for path in glob.glob(os.path.join(ROOT, "Sources", target, "**", "*.swift"), recursive=True)]
    for name in {n for n in names if names.count(n) > 1}:
        sys.exit(f"RiftwayApp and RiftwayCore both have a {name}: rename one")
    for path in glob.glob(os.path.join(data, "*.stringsdata")):
        info = json.load(open(path, encoding="utf-8"))
        target = os.path.relpath(info["source"], os.path.join(ROOT, "Sources")).split(os.sep)[0]
        if target not in keys or not os.path.exists(info["source"]):
            continue
        for entries in info["tables"].values():
            for entry in entries:
                # "%@ · %@" has nothing to translate.
                if re.search(r"[^\W\d_]", SPECIFIER.sub("", entry["key"])):
                    keys[target].setdefault(entry["key"], f"{os.path.basename(info['source'])}:{entry['location']['startingLine']}")
    return keys


def check():
    problems, code = [], in_code()
    for table, (_, language, target) in TABLES.items():
        path = os.path.join(FOLDER, f"{language}.lproj", f"{table}.strings")
        strings = read(path) if os.path.exists(path) else {}
        for key, where in sorted(code[target].items(), key=lambda item: item[1]):
            if key not in strings:
                problems.append(f"{where}: no {language} text for {json.dumps(key, ensure_ascii=False)}")
            elif specifiers(key) != specifiers(strings[key]):
                problems.append(f"{where}: other arguments in {json.dumps(strings[key], ensure_ascii=False)}")
        for key in sorted(set(strings) - set(code[target])):
            problems.append(f"{table}.strings ({language}): not in the code: {json.dumps(key, ensure_ascii=False)}")
    print("\n".join(problems) or f"{sum(map(len, code.values()))} texts, all translated")
    return 1 if problems else 0


def install(resources):
    for path in glob.glob(os.path.join(FOLDER, "*.lproj", "*.strings")):
        write(os.path.join(resources, os.path.relpath(path, FOLDER)), read(path))
    for table, (source, language, _) in TABLES.items():
        keys = read(os.path.join(FOLDER, f"{language}.lproj", f"{table}.strings"))
        write(os.path.join(resources, f"{source}.lproj", f"{table}.strings"), {key: key for key in keys})
    return 0


if __name__ == "__main__":
    if sys.argv[1:] == ["check"]:
        sys.exit(check())
    if len(sys.argv) == 3 and sys.argv[1] == "install":
        sys.exit(install(sys.argv[2]))
    sys.exit(__doc__)
