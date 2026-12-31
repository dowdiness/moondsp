#!/usr/bin/env python3
"""Compile the hosts as a module of their own (#825).

They will live in one, where the compiler refuses packages under `internal/`
and warns of what is marked `#internal`. Here they still can use both, so this
moves them out in a copy and asks the compiler.
"""
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

HOSTS = [
    "browser", "browser_authoring", "browser_test", "clap_engine", "clap_host", "clap_plugin",
    "cli", "cmd", "examples/compose", "examples/render-to-file",
]
# The editor compiles a score in one program and plays it in another. What goes between
# them has no public form yet.
UNTIL_SCORES_CAN_BE_SENT = {
    ("browser/playback_host_wbtest.mbt", "two_instances"),
    ("browser/score_host.mbt", "two_instances"),
    ("browser_authoring/authoring.mbt", "two_instances"),
    ("browser_authoring/authoring_wbtest.mbt", "score_compilation"),
    ("browser_authoring/authoring_wbtest.mbt", "two_instances"),
    ("browser_authoring/heading.mbt", "sound_bank"),
}
LIBRARY = "dowdiness/moondsp"

root = Path(__file__).resolve().parent.parent
quickcheck = re.search(r'"moonbitlang/quickcheck@[^"]+"', (root / "moon.mod").read_text())[0]
version = re.search(r'^version = "([^"]+)"', (root / "moon.mod").read_text(), re.M)[1]
files = subprocess.run(
    ["git", "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
    cwd=root, check=True, capture_output=True, text=True,
).stdout.split("\0")

with tempfile.TemporaryDirectory() as directory:
    work = Path(directory).resolve()
    for name in filter(None, files):
        if not (root / name).is_file() or name.startswith(("web/", "docs/", "specs/")):
            continue
        is_host = any(name.startswith(host + "/") for host in HOSTS)
        to = work / ("hosts" if is_host else "library") / name
        to.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(root / name, to)
    own = re.compile(rf'"{LIBRARY}/({"|".join(HOSTS)})(?=[/"])')
    for manifest in (work / "hosts").rglob("moon.pkg"):
        manifest.write_text(own.sub(r'"dowdiness/hosts/\1', manifest.read_text()))
    (work / "hosts/moon.mod").write_text(
        'name = "dowdiness/hosts"\nversion = "0.1.0"\n'
        f'import {{\n  "{LIBRARY}@{version}",\n  {quickcheck},\n}}\n'
    )
    (work / "moon.work").write_text('members = [\n  "library",\n  "hosts",\n]\n')
    result = subprocess.run(
        ["moon", "-C", str(work / "hosts"), "check", "--target", "all"],
        capture_output=True, text=True,
    )
    output = result.stdout + result.stderr

found = set()
places = 0
for block in re.split(r"\n(?=\S*(?:Warning|Error):? ?\[|\[E?\d+\])", output):
    alert = re.search(r"\(alert_(\w+)\)", block)
    place = re.search(r"/hosts/(\S+?\.mbt):\d+", block)
    if alert and place:
        found.add((place[1], alert[1]))
        places += 1
unread = len(re.findall(r"^Warning: \[", output, re.M)) - places

new = found - UNTIL_SCORES_CAN_BE_SENT
gone = UNTIL_SCORES_CAN_BE_SENT - found
if result.returncode or new or gone or unread:
    if result.returncode or new or unread:
        print(output, file=sys.stderr)
    for name, alert in sorted(new):
        print(f"ERROR: {name} uses what the library marks #internal({alert})", file=sys.stderr)
    for name, alert in sorted(gone) if not result.returncode else []:
        print(f"ERROR: {name} no longer uses #internal({alert}): take it off the list", file=sys.stderr)
    if unread:
        print(f"ERROR: {unread} warnings are no uses of #internal that this can read", file=sys.stderr)
    sys.exit(1)
print("OK: the hosts compile outside the module of the library.")
