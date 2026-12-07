#!/usr/bin/env python3
"""Fail when a call reachable from a `Sequencer`, `StepCursor`, `Steps`, or
`Clock` method other than their constructors can allocate, in the generated
native C of scripts/native_render_allocations.

Every call reachable from those methods, on every path and for every payload
type the probe plays, must be a MoonBit function of the program or one of
NON_ALLOCATING. A method the compiler inlined into the probe has no body of its
own; it is reported, not checked.
"""

import os
import re
import subprocess
import sys

PACKAGE = "scripts/native_render_allocations"
# A type's methods, by the length-prefixed names of the type and its constructor.
TYPES = (
    ("9Sequencer", "9Sequencer9Sequencer"),
    ("10StepCursor", "10StepCursor10StepCursor"),
    ("5Steps", "5Steps5Steps"),
    ("5Clock", "5Clock8at__start"),
)
METHODS = (
    "begin__block",
    "next__onset",
    "onset__offset",
    "next__step",
    "step__offset",
    "step__payload",
    "current__step",
    "step__phase",
    "step__phase__num",
    "step__phase__den",
    "start",
    "stop",
    "is__running",
    "set__tempo",
    "advance",
    "reset",
    "play",
    "at",
    "set",
    "publish",
)
REQUIRED = ("begin__block", "next__onset", "next__step", "set")

NON_ALLOCATING = {
    "Moonbit_array_length",
    "Moonbit_object_tag",
    "moonbit_panic",
    "moonbit_incref",
    "moonbit_decref",
    "moonbit_incref_cycle_free",
    "moonbit_decref_cycle_free",
}

C_KEYWORDS = {"if", "while", "for", "switch", "return", "sizeof"}

DEFINITION = re.compile(r"^(?:static )?[A-Za-z_][\w\s*]*?\b(_M0\w+)\([^;{]*?\)\s*\{", re.M)
CALL = re.compile(r"\b(\w+)\s*\(")
ALIAS = re.compile(r"^#define (_M0\w+) (\w+)$", re.M)


def generated_c():
    output = subprocess.run(
        ["moon", "build", "--target", "native", "--release", "--quiet", PACKAGE],
        check=True,
        capture_output=True,
        text=True,
        env={**os.environ, "NEW_MOON_MOD": "0"},
    ).stdout
    match = re.search(r" native +([^\n]+)\.exe", output)
    if match is None:
        sys.exit(f"{PACKAGE}: moon build reported no native executable")
    with open(match.group(1) + ".c") as source:
        return source.read()


def bodies(source):
    found = {}
    for match in DEFINITION.finditer(source):
        start = match.end() - 1
        depth = 0
        end = start
        while True:
            depth += {"{": 1, "}": -1}.get(source[end], 0)
            if depth == 0:
                break
            end += 1
        found[match.group(1)] = source[start:end]
    return found


def main():
    source = generated_c()
    functions = bodies(source)
    aliases = dict(ALIAS.findall(source))
    def method(name):
        for owner, constructor in TYPES:
            match = re.search(rf"transport{owner}\d+(\w+?)G", name)
            if match and constructor not in name:
                return match.group(1)
        return None

    roots = [name for name in functions if method(name) is not None]
    found = {method(name) for name in roots}
    missing = [m for m in REQUIRED if m not in found]
    if missing:
        sys.exit(f"{PACKAGE}: no {', '.join(missing)} in the program")
    inlined = [m for m in METHODS if m not in found]
    if inlined:
        print(f"not in the program or inlined, not checked: {', '.join(inlined)}")
    seen = set()
    pending = list(roots)
    offending = []
    while pending:
        name = pending.pop()
        if name in seen:
            continue
        seen.add(name)
        body = functions[name]
        if "->code" in body or re.search(r"\(\*\w+\)\s*\(", body):
            offending.append(f"{name}: indirect call")
        for callee in CALL.findall(body):
            target = aliases.get(callee, callee)
            if callee in functions:
                pending.append(callee)
            elif target not in NON_ALLOCATING and callee not in C_KEYWORDS:
                offending.append(f"{name}: {target}")
    for call in sorted(set(offending)):
        print(f"  {call}")
    print(
        f"{len(roots)} Sequencer, StepCursor, Steps and Clock functions: "
        f"{'may allocate' if offending else 'ok'}"
    )
    sys.exit(1 if offending else 0)


if __name__ == "__main__":
    main()
