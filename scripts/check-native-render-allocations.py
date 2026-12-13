#!/usr/bin/env python3
"""Fail when a call reachable from audited render-path types (`Sequencer`,
`StepCursor`, `Steps`, `Clock`, `BandLimitedOscillator`,
`FractionalDelayLine`, `dsp`'s `Adsr` and its `Segment`, `dsp`'s
`Oscillator`, `PhaseStep`, `StepSmoother` and `Ramp`, and the #458 voice
prototypes in proto/float_voice and proto/float_voice/study)
other than their constructors can allocate, in the generated native C of
scripts/native_render_allocations.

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
# Audited types by (length-prefixed package, length-prefixed type, excluded symbols).
# Constructors allocate by design; FractionalDelayLine::set_delay_samples calls
# abort() on capacity mismatch (which emits moonbit_eprintln).
TYPES = (
    ("9transport", "9Sequencer", ("9Sequencer9Sequencer",)),
    ("9transport", "10StepCursor", ("10StepCursor10StepCursor",)),
    (
        "9transport",
        "5Steps",
        ("5Steps5Steps", "5Steps12from__layout"),
    ),
    ("9transport", "5Clock", ("5Clock9at__start",)),
    (
        "3dsp",
        "21BandLimitedOscillator",
        ("21BandLimitedOscillator21BandLimitedOscillator",),
    ),
    (
        "3dsp",
        "19FractionalDelayLine",
        (
            "19FractionalDelayLine27FractionalDelayLine_2einner",
            "19FractionalDelayLine19FractionalDelayLine",
            "19FractionalDelayLine19set__delay__samples",
        ),
    ),
    # The envelope since #458 stage C1; `configure` runs during render when a
    # graph sets a parameter.
    ("3dsp", "4Adsr", ("4Adsr4Adsr",)),
    ("3dsp", "7Segment", ("7Segment7resting",)),
    # The Q0.32 oscillator since #458 stage C2. `PhaseStep::from_hz(freq_hz, rate)`
    # raises on a frequency that is not finite, and `from_valid` aborts with
    # a message.
    ("3dsp", "10Oscillator", ("10Oscillator10Oscillator",)),
    # The glide and the ramp since #458 stage C3.
    ("3dsp", "12StepSmoother", ("12StepSmoother12StepSmoother",)),
    ("3dsp", "4Ramp", ("4Ramp4Ramp",)),
    ("3dsp", "9PhaseStep", ("9PhaseStep8from__hz", "9PhaseStep11from__valid")),
    # #458 stage B candidates and comparison variants. Their constructors
    # allocate; `StepQ32::from_turns` prepares a step and raises on NaN.
    ("12float__voice", "7StepQ32", ("7StepQ3211from__turns",)),
    ("12float__voice", "6OscQ32", ("6OscQ326OscQ32",)),
    ("12float__voice", "7Segment", ("7Segment7resting",)),
    ("12float__voice", "4Ramp", ("4Ramp4Ramp",)),
    ("12float__voice", "8Envelope", ("8Envelope8Envelope",)),
    ("12float__voice", "7OneShot", ("7OneShot7OneShot",)),
    ("12float__voice", "12StepSmoother", ("12StepSmoother12StepSmoother",)),
    ("5study", "8HitVoice", ("8HitVoice8HitVoice",)),
    ("5study", "8OscFloat", ("8OscFloat8OscFloat",)),
    ("5study", "15OscDoubleNarrow", ("15OscDoubleNarrow15OscDoubleNarrow",)),
    ("5study", "13OscDoublePoly", ("13OscDoublePoly13OscDoublePoly",)),
    ("5study", "10RampDouble", ("10RampDouble10RampDouble",)),
    ("5study", "10AdsrDouble", ("10AdsrDouble10AdsrDouble",)),
    ("5study", "9AdsrFloat", ("9AdsrFloat9AdsrFloat",)),
    (
        "5study",
        "18StepSmootherDouble",
        ("18StepSmootherDouble18StepSmootherDouble",),
    ),
)
METHODS = (
    "begin__block",
    "next__onset",
    "next__step",
    "current__step",
    "step__phase",
    "start",
    "stop",
    "is__running",
    "set__tempo",
    "advance",
    "position",
    "reset",
    "play",
    "at",
    "set",
    "publish",
    "tick__waveform",
    "tick__waveform__offset",
    "process__waveform",
    "phase",
    "set__phase",
    "copy__state__from",
    "read",
    "write",
    "tick",
    "tick__with__delay",
    "process",
    "process__modulated",
    "set__feedback",
    "delay__samples",
    "feedback",
    "max__delay__samples",
    "set__target",
    "enter",
    "move__to",
)
# Public, non-constructor methods of each audited #458 prototype type, in the
# prototype packages only (`dsp` has a `Ramp`, `StepSmoother` and `Segment`
# of its own). Keeping this inventory type-scoped prevents a same-named
# method on another type from masking a missing probe call. Factories and
# constructors are intentionally excluded; expected inlining exceptions must
# name a pair and explain why.
PROTOTYPE_PACKAGES = ("12float__voice", "5study")
PROTOTYPE_METHODS = {
    "7StepQ32": ("turns", "units", "of__units", "from__turns__float"),
    "6OscQ32": ("reset", "phase__units", "phase", "set__phase__units", "copy__state__from", "tick__sine", "tick__sine__offset"),
    "7Segment": (),
    "4Ramp": ("current", "reset", "set__target", "target", "tick"),
    "8Envelope": ("configure", "stage", "level", "gate__on", "gate__off", "reset", "copy__state__from", "tick"),
    "7OneShot": ("stage", "level", "strike", "strike__at__peak", "reset", "tick"),
    "12StepSmoother": ("current", "target", "reset", "set__target", "tick"),
    "8HitVoice": ("strike", "tick", "render"),
    "8OscFloat": ("phase", "set__phase", "tick__sine"),
    "15OscDoubleNarrow": ("phase", "set__phase", "tick__sine"),
    "13OscDoublePoly": ("phase", "set__phase", "tick__sine"),
    "10RampDouble": ("current", "target", "reset", "set__target", "tick"),
    "10AdsrDouble": ("configure", "stage", "level", "gate__on", "gate__off", "reset", "copy__state__from", "tick"),
    "9AdsrFloat": ("configure", "stage", "level", "gate__on", "gate__off", "tick"),
    "18StepSmootherDouble": ("set__target", "current", "tick"),
}
# Pairs moonc inlines leave no function: the script sees only that they are
# absent, not that the helper still calls them. Dropping such a call from
# `probe_float_voice_accessors` goes unnoticed (their bodies read fields or do
# a few arithmetic operations and cannot allocate); a pair found as a function
# fails as a stale waiver.
EXPECTED_INLINED = {
    (owner, method_name): "inlined into probe_float_voice_accessors; audited from the helper body"
    for owner, method_names in {
        "10AdsrDouble": ("copy__state__from", "gate__on", "level", "reset", "stage"),
        "10RampDouble": ("current", "reset", "target"),
        "12StepSmoother": (),
        "13OscDoublePoly": ("phase", "set__phase"),
        "15OscDoubleNarrow": ("phase", "set__phase"),
        "18StepSmootherDouble": ("current", "set__target"),
        "4Ramp": ("target",),
        "6OscQ32": ("copy__state__from", "phase", "phase__units", "reset", "set__phase__units"),
        "7StepQ32": ("turns", "units"),
        "8Envelope": ("stage",),
        "7OneShot": ("stage",),
        "8OscFloat": ("phase", "set__phase"),
        "9AdsrFloat": ("gate__on", "level", "stage"),
    }.items()
    for method_name in method_names
}
EXPECTED_INLINED.update({
    ("7StepQ32", "of__units"): "inlined into StepSmoother::tick; audited from the caller",
})
REQUIRED = (
    "begin__block",
    "next__onset",
    "next__step",
    "set",
    "read",
    "tick__with__delay",
    "process",
    "process__modulated",
    "tick__sine",
    "strike",
    "render",
    "from__turns__float",
)
# Methods a type must contribute itself, where another audited type has a
# method of the same name that would otherwise stand in for it.
REQUIRED_BY_TYPE = (
    (
        "3dsp",
        "21BandLimitedOscillator",
        ("tick__waveform", "tick__waveform__offset", "process__waveform"),
    ),
    ("3dsp", "10Oscillator", ("tick__waveform", "tick__waveform__offset")),
    # `set_target` only stores, and is inlined into the probe.
    ("3dsp", "12StepSmoother", ("tick",)),
    ("3dsp", "4Ramp", ("tick", "set__target")),
)

NON_ALLOCATING = {
    "Moonbit_array_length",
    "Moonbit_object_tag",
    # Reads the tag bits of a `#valtype` enum held inline: a mask, no call.
    "Moonbit_tag_from_header",
    "moonbit_panic",
    "moonbit_incref",
    "moonbit_decref",
    "moonbit_incref_cycle_free",
    "moonbit_decref_cycle_free",
    "fabs",
    "fabsf",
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
        for pkg, owner, excluded in TYPES:
            match = re.search(rf"{pkg}{owner}\d+(\w+?)(?:_2einner)?(?:G|$)", name)
            if match and not any(skip in name for skip in excluded):
                method_name = match.group(1)
                prototype = pkg in PROTOTYPE_PACKAGES and owner in PROTOTYPE_METHODS
                return (owner, method_name) if prototype else method_name
        return None

    roots = [name for name in functions if method(name) is not None]
    roots.extend(name for name in functions if "probe__float__voice__accessors" in name)
    found = {method(name) for name in roots if method(name) is not None}
    prototype_found = {pair for pair in found if isinstance(pair, tuple)}
    expected_pairs = {
        (owner, method_name)
        for owner, methods in PROTOTYPE_METHODS.items()
        for method_name in methods
    }
    missing_pairs = sorted(expected_pairs - prototype_found - set(EXPECTED_INLINED))
    if missing_pairs:
        formatted = ", ".join(f"{owner}::{name}" for owner, name in missing_pairs)
        sys.exit(f"{PACKAGE}: prototype methods missing from probe: {formatted}")
    inlined_pairs = sorted(set(EXPECTED_INLINED) - prototype_found)
    stale_waivers = sorted(set(EXPECTED_INLINED) & prototype_found)
    if stale_waivers:
        formatted = ", ".join(f"{owner}::{name}" for owner, name in stale_waivers)
        sys.exit(f"{PACKAGE}: stale inlining waiver; function is present: {formatted}")
    for owner, name in inlined_pairs:
        print(f"inlined into audited caller, not checked separately: {owner}::{name} ({EXPECTED_INLINED[(owner, name)]})")
    found_names = {
        item[1] if isinstance(item, tuple) else item
        for item in found
    }
    missing = [m for m in REQUIRED if m not in found_names]
    missing += [
        f"{pkg}::{owner}::{name}"
        for pkg, owner, names in REQUIRED_BY_TYPE
        for name in names
        if not any(
            re.search(rf"{pkg}{owner}\d+{name}(?:_2einner)?(?:G|$)", root)
            for root in roots
        )
    ]
    if missing:
        sys.exit(f"{PACKAGE}: no {', '.join(missing)} in the program")
    inlined = [m for m in METHODS if m not in found_names]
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
        f"{len(roots)} Sequencer, StepCursor, Steps, Clock, "
        f"BandLimitedOscillator, FractionalDelayLine, Adsr, Oscillator, PhaseStep, "
        f"StepSmoother, Ramp and proto/float_voice functions: "
        f"{'may allocate' if offending else 'ok'}"
    )
    sys.exit(1 if offending else 0)


if __name__ == "__main__":
    main()
