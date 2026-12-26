#!/usr/bin/env python3
"""Generates Limelight/NineDMobile/NineDThirdPartyLicenses.txt: the licence notices of
Tailscale, Go and every other Go module that is really linked into Ninelink.xcframework
(shown in the app under Settings > About > Open source licences).

The list comes from "go list -deps" with the same GOOS, GOARCH and tags as the iOS build,
the texts from the module cache (every LICENSE / COPYING / NOTICE / PATENTS file between a
linked package and the root of its module) and from GOROOT. Identical texts are printed once.

  python3 ninelink/gen-licenses.py          write the file
  python3 ninelink/gen-licenses.py --check  exit 1 if the committed file is out of date

Needs Go on PATH (or GO=/path/to/go) and the modules of ninelink/go.mod in the cache.
No package is compiled and cgo is not used.
"""

import os
import re
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "Limelight", "NineDMobile", "NineDThirdPartyLicenses.txt")
GO = os.environ.get("GO", "go")
NAME = re.compile(r"^(LICEN[CS]E|COPYING|NOTICE|PATENTS)([._-].*)?$", re.IGNORECASE)
TEXT_SUFFIX = ("", ".txt", ".md", ".rst")
RULE = "=" * 72


def go(*args, **env):
    full = dict(os.environ, **env)
    out = subprocess.run([GO, *args], cwd=HERE, env=full, stdout=subprocess.PIPE, check=True)
    return out.stdout.decode("utf-8")


def read(path):
    with open(path, "rb") as f:
        text = f.read().decode("utf-8", "replace")
    text = text.replace("\r\n", "\n").replace("\r", "\n").replace("\f", "\n")
    return "\n".join(line.rstrip() for line in text.split("\n")).strip("\n")


def licence_files(directory):
    names = [n for n in os.listdir(directory)
             if NAME.match(n) and os.path.isfile(os.path.join(directory, n))
             and os.path.splitext(n)[1].lower() in TEXT_SUFFIX]
    return [os.path.join(directory, n) for n in sorted(names)]


def collect():
    fmt = "{{if .Module}}{{.Module.Path}}\t{{.Module.Version}}\t{{.Module.Dir}}\t{{.Dir}}{{end}}"
    # Same flags as ninelink/build-xcframework.sh; "bind" is what gomobile adds
    rows = go("list", "-deps", "-tags", "ts_omit_logtail", "-f", fmt,
              ".", "golang.org/x/mobile/bind",
              GOOS="ios", GOARCH="arm64", CGO_ENABLED="1").splitlines()
    found = {}      # (component, file label) -> text
    components = set()
    goroot = go("env", "GOROOT").strip()
    version = go("env", "GOVERSION").strip()
    go_name = "The Go programming language, runtime and standard library (%s)" % version
    components.add(go_name)
    for path in licence_files(goroot):
        found[(go_name, os.path.basename(path))] = read(path)
    for row in rows:
        if not row:
            continue
        module, mod_version, root, pkg = row.split("\t")
        if not mod_version:
            continue    # our own module (GPLv3, like the app)
        name = "%s %s" % (module, mod_version)
        components.add(name)
        directory = os.path.normpath(pkg)
        root = os.path.normpath(root)
        while True:
            for path in licence_files(directory):
                label = os.path.relpath(path, root).replace(os.sep, "/")
                found[(name, label)] = read(path)
            if directory == root or len(directory) <= len(root):
                break
            directory = os.path.dirname(directory)
    missing = [c for c in sorted(components) if not any(k[0] == c for k in found)]
    if missing:
        sys.exit("no licence file for: " + ", ".join(missing))
    return components, found


def order(component):
    # Tailscale first, then Go, then the rest by name
    if component.startswith("tailscale.com "):
        return (0, component)
    if component.startswith("The Go "):
        return (1, component)
    return (2, component)


def render():
    components, found = collect()
    lines = [
        "9D Remote: open source components of \"Play away from home\"",
        "",
        "\"Play away from home\" uses the open source client code of Tailscale and the",
        "other components listed here, built into this app. 9D Remote is not affiliated",
        "with, or endorsed by, Tailscale Inc. or any of these projects. \"Tailscale\" is a",
        "trademark of Tailscale Inc.",
        "",
        "Components:",
    ]
    lines += ["  - " + c for c in sorted(components, key=order)]
    groups = {}     # text -> [labels]
    for (component, label), text in sorted(found.items(), key=lambda i: (order(i[0][0]), i[0][1])):
        groups.setdefault(text, []).append("%s: %s" % (component, label))
    for text, labels in groups.items():
        lines += ["", RULE] + labels + [RULE, "", text]
    return "\n".join(lines) + "\n"


def main():
    text = render()
    if "--check" in sys.argv[1:]:
        try:
            with open(OUT, "rb") as f:
                old = f.read().decode("utf-8").replace("\r\n", "\n")
        except OSError:
            old = ""
        if old != text:
            print("NineDThirdPartyLicenses.txt is out of date: run ninelink/gen-licenses.py")
            sys.exit(1)
        print("NineDThirdPartyLicenses.txt is up to date")
        return
    with open(OUT, "wb") as f:
        f.write(text.encode("utf-8"))
    print("wrote %s (%d bytes)" % (os.path.normpath(OUT), len(text.encode("utf-8"))))


if __name__ == "__main__":
    main()
