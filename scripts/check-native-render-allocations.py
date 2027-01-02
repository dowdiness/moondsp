#!/usr/bin/env python3
"""Fail when a call reachable from audited render-path types (`Track`, `Playhead`, `Cue`, `Clip`, `LoopView`, `StepView`, `Steps`,
`Clock`,
`FractionalDelayLine`, `dsp`'s `Adsr` and its `Segment`, `dsp`'s
`Oscillator`, `PhaseStep`, `StepSmoother` and `Ramp`, the #458 voice
built from them in scripts/float_study/hit_voice, and a voice that takes a
new note at a step boundary)
other than their setup methods can allocate, in the generated native C of
scripts/native_render_allocations. Likewise for `Player::process` in that of
scripts/player_allocations: the score, the voices, the effects and the mix.

Every call reachable from those methods, on every path and for every payload
type the probe plays, must be a MoonBit function of the program or one of
NON_ALLOCATING. The audit includes the whole play_edits caller for each
payload so that inlined step edits and view accessors are checked too.
Other probes only cover methods with a body in the generated program.
"""

import re
import subprocess
import sys

PACKAGE = "scripts/native_render_allocations"
# Audited types by (length-prefixed package, length-prefixed type, excluded symbols).
# Constructors allocate by design; FractionalDelayLine::set_delay_samples calls
# abort() on capacity mismatch (which emits moonbit_eprintln).
TYPES = (
    ("9transport", "5Track", ("5Track5Track", "5Track13Track_2einner", "5Track3cue")),
    ("9transport", "8Playhead", ("8Playhead3new",)),
    ("9transport", "3Cue", ()),
    ("9transport", "4Clip", ("4Clip3new",)),
    ("9transport", "8LoopView", ("8LoopView8LoopView",)),
    ("9transport", "8StepView", ()),
    (
        "9transport",
        "5Steps",
        ("5Steps5Steps", "5Steps13Steps_2einner", "5Steps4over",
         "5Steps12over_2einner", "5Steps8generate", "5Steps16generate_2einner"),
    ),
    ("9transport", "5Clock", ("5Clock9at__start",)),
    ("9transport", "5Block", ()),
    ("9transport", "6Timing", ("6Timing6Timing", "6Timing14Timing_2einner")),
    (
        "3dsp",
        "19FractionalDelayLine",
        (
            "19FractionalDelayLine27FractionalDelayLine_2einner",
            "19FractionalDelayLine19FractionalDelayLine",
            "19FractionalDelayLine19set__delay__samples",
        ),
    ),
    # The past of a sound, and what keeps its loops from growing.
    ("3dsp", "3Ago", ("3Ago3Ago", "3Ago11Ago_2einner", "3Ago18is__valid__longest")),
    ("3dsp", "12LoopLoudness", ("12LoopLoudness12LoopLoudness",)),
    ("3dsp", "10Waveshaper", ("10Waveshaper10Waveshaper",)),
    ("3dsp", "10SampleHold", ("10SampleHold10SampleHold",)),
    ("3dsp", "4Comb", ("4Comb4Comb",)),
    ("3dsp", "3Lfo", ("3Lfo3Lfo", "3Lfo11Lfo_2einner")),
    ("3dsp", "9ModalBank", ("9ModalBank9ModalBank",)),
    (
        "3dsp",
        "10MonoReverb",
        ("10MonoReverb10MonoReverb", "10MonoReverb18MonoReverb_2einner"),
    ),
    # Its `range` is asked when a sound is built.
    ("3dsp", "11Calculation", ("11Calculation5range",)),
    # The envelope since #458 stage C1; its setters run during render when a
    # graph sets a parameter.
    ("3dsp", "4Adsr", ("4Adsr4Adsr",)),
    ("3dsp", "7Segment", ("7Segment7resting",)),
    ("3dsp", "5Shape", ("5Shape5Shape",)),
    ("3dsp", "3Svf", ("3Svf3Svf",)),
    # The Q0.32 oscillator since #458 stage C2. `PhaseStep::from_hz(freq_hz, rate)`
    # raises on a frequency that is not finite, and `assume_valid` aborts with
    # a message.
    ("3dsp", "10Oscillator", ("10Oscillator10Oscillator",)),
    # The glide and the ramp since #458 stage C3.
    ("3dsp", "12StepSmoother", ("12StepSmoother12StepSmoother",)),
    ("3dsp", "4Ramp", ("4Ramp4Ramp",)),
    ("3dsp", "9PhaseStep", ("9PhaseStep8from__hz", "9PhaseStep17assume__valid__hz")),
    # The voice the #458 measurements time; its constructor allocates.
    ("10hit__voice", "8HitVoice", ("8HitVoice8HitVoice",)),
    # Zero-allocation Euclidean rhythm and deterministic random leaves (#667).
    # Rhythm's error-raising constructor only allocates on its raise RhythmError
    # branches (happy path returns #valtype by value on the stack).
    (
        "6rhythm",
        "6Rhythm",
        ("6Rhythm6euclid", "6Rhythm14euclid_2einner"),
    ),
    ("6random", "12RandomStream", ()),
    (
        "4time",
        "8Rational",
        (
            "8Rational6output",
            "8Rational10to__string",
            "8Rational8to__repr",
        ),
    ),
    # A pad's note in the scale being played.
    ("7harmony", "5Scale", ()),
)
METHODS = (
    "next__block",
    "next__hit",
    "next",
    "set__loop__length",
    "set__step__rate",
    "timing",
    "set__timing",
    "is__straight",
    "swing",
    "delay",
    "index",
    "payload",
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
    "sync",
    "tick__waveform",
    "tick__waveform__offset",
    "fill__waveform",
    "phase",
    "set__phase",
    "copy__state__from",
    "read",
    "write",
    "tick",
    "tick__with__delay",
    "process__in__place",
    "process__modulated__in__place",
    "set__feedback",
    "delay__samples",
    "feedback",
    "max__delay__samples",
    "set__target",
    "enter",
    "move__to",
    "hit",
    "rotated",
    "with__seed",
    "with__channel",
    "u53",
    "unit__double",
    "bipolar__double",
    "unit__float",
    "bipolar__float",
    "passes",
    "set__times",
    "reach",
    "limit",
    "release",
    "hold",
)
REQUIRED = (
    "next__block",
    "next__hit",
    "next",
    "set",
    "read",
    "tick__with__delay",
    "process__in__place",
    "process__modulated__in__place",
    "tick__sine",
    "strike",
    "render",
)
# Methods a type must contribute itself, where another audited type has a
# method of the same name that would otherwise stand in for it.
REQUIRED_BY_TYPE = (
    ("9transport", "5Track", ("next", "next__hit")),
    ("9transport", "5Clock", ("next__block",)),
    ("9transport", "8Playhead", ("take__pending", "index", "phase", "payload")),
    ("9transport", "4Clip", ("sync",)),
    ("9transport", "8LoopView", ("read",)),
    ("9transport", "5Steps", ("set__loop__length", "set", "at")),
    (
        "3dsp",
        "10Oscillator",
        ("tick__waveform", "tick__waveform__offset", "tick__pulse", "fill__waveform"),
    ),
    (
        "3dsp",
        "4Adsr",
        (
            "tick", "gate__on", "gate__off", "gate__on__with",
            "set__attack", "set__decay", "set__sustain", "set__release",
        ),
    ),
    ("3dsp", "3Ago", ("set__times", "reach", "read", "write", "reset")),
    ("3dsp", "10Waveshaper", ("tick",)),
    ("3dsp", "10SampleHold", ("tick",)),
    ("3dsp", "4Comb", ("tick",)),
    ("3dsp", "3Lfo", ("tick", "fill", "reset")),
    ("3dsp", "9ModalBank", ("tick", "process__in__place", "reset")),
    ("3dsp", "10MonoReverb", ("tick", "process__in__place", "reset")),
    ("3dsp", "11Calculation", ("run",)),
    ("3dsp", "12LoopLoudness", ("limit",)),
    (
        "3dsp",
        "5Shape",
        (
            "tick", "gate__on", "gate__off", "set__attack", "set__hold",
            "set__decay", "set__sustain", "set__release",
        ),
    ),
    ("3dsp", "3Svf", ("set__cutoff", "tick__mode", "set__q")),
    # `set_target` only stores, and is inlined into the probe.
    ("3dsp", "12StepSmoother", ("tick",)),
    ("3dsp", "4Ramp", ("tick", "set__target")),
    ("10hit__voice", "8HitVoice", ("strike", "tick", "render")),
    (
        "4time",
        "8Rational",
        (
            "Rational", "floor", "ceil", "fract", "reciprocal", "lcm",
            "checked", "add__checked", "sub__checked", "mul__checked",
            "div__checked", "neg__checked", "reciprocal__checked",
        ),
    ),
    ("7harmony", "5Scale", ("degree__to__midi", "quantize")),
    # `Span::{length, shift}` are inlined into `probe_rational`,
    # which is itself audited below.
)

NON_ALLOCATING = {
    "Moonbit_array_length",
    "Moonbit_object_tag",
    # The two moonbit_runtime.h macros pack and read inline enum tags
    # using only bit shifts and masks, including an Option's payload tag.
    "Moonbit_make_regular_object_header",
    "Moonbit_tag_from_header",
    # Count bits, with __builtin_popcount where the C compiler has it.
    "moonbit_popcnt32",
    "moonbit_popcnt64",
    # C's square roots: `math.pow` uses one for a decay's pace, a `Waveshaper` the other.
    "sqrt",
    "sqrtf",
    "moonbit_panic",
    "moonbit_ctz32",
    "moonbit_ctz64",
    "moonbit_incref",
    "moonbit_decref",
    "moonbit_incref_cycle_free",
    "moonbit_decref_cycle_free",
    "fabs",
    "fabsf",
    "sin",
    "cos",
}

# What the C of a larger program inlines of its reference counts.
REFERENCE_COUNTS = {
    "Moonbit_object_header",
    "Moonbit_rc_count",
    "Moonbit_set_rc_count",
    "moonbit_free",
}

PLAYER = "scripts/player_allocations"
PLAYER_ROOT = "6player6Player15process_2einner"
# What a pool calls for each voice if the host observes them. Another function makes it, and
# before the render, so that nothing in a render names it.
VOICE_OBSERVER = "16PatternScheduler11tap__voicesC"
PLAYER_INDIRECT = (
    # These report to the host if it asked for it. What it does then is its own matter.
    "16PatternScheduler8dispatch",
    "10FollowFeed5value",
    "16PatternScheduler11tap__voicesC",
    # This reports to the scheduler, see `VOICE_OBSERVER`.
    "9VoicePool15process_2einner",
    # These ask a function of the scheduler for a value or for yes or no.
    "9VoicePool15stage__note__on",
    "9VoicePool16note__on_2einner",
    "9VoiceSlot4push",
    "9scheduler7Effects3any",
    "10FixedArray3anyGRP39dowdiness7moondsp9scheduler4Pool",
)
PLAYER_TRUSTED = (
    # `key_slot` is made with room for the one key that it ever holds.
    ("7Refusal12invalid__mix", "5Array4push"),
)
SCORE_TRUSTED = (
    # A score that is larger than each before it is given room when it is taken.
    ("4core10make__room", "10ScoreQuery3fit"),
)
# What the score, the voices and the mix are made of. Without one of them the audit would
# say nothing of it.
PLAYER_REACHES = (
    "9VoicePool16note__on_2einner",
    "9VoicePool15process_2einner",
    "13CompiledGraph6render",
    "12SamplePlayer6render",
    "12DuckEnvelope4fill",
    "9scheduler6Effect6render",
    "9scheduler5Space6render",
    "12StereoReverb7process",
    "11StereoDelay7process",
    "14MasterDynamics18process__in__place",
)

C_KEYWORDS = {"if", "while", "for", "switch", "return", "sizeof"}

DEFINITION = re.compile(r"^(?:static )?[A-Za-z_][\w\s*]*?\b(_M0\w+)\([^;{]*?\)\s*\{", re.M)
CALL = re.compile(r"\b(\w+)\s*\(")
CLOSURE = re.compile(r"&(\w+)\$closure\b")
# A function that is given as it is, as in `any(Pool::sounds)`, has a name of its own for that.
GIVEN = re.compile(r"\b(_M0\w+)\s*=\s*\([^()]*\)\s*&(\w+)\$closure\.data;")
# Only a literal printed immediately before a terminal panic is outside playback.
MESSAGE_BEFORE_PANIC = re.compile(
    r"moonbit_eprintln\(\(moonbit_string_t\)moonbit_string_literal_\d+\.data\);\s*(?=moonbit_panic\(\);)"
)
ALIAS = re.compile(r"^#define (_M0\w+) (\w+)$", re.M)
# `@math.pow` of the core library, in a generated name.
POW = "4math3pow"


def generated_c(package):
    output = subprocess.run(
        ["moon", "build", "--target", "native", "--release", "--quiet", package],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    match = re.search(r" native +([^\n]+)\.(?:exe|a)\n", output)
    if match is None:
        sys.exit(f"{package}: moon build reported no native program")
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
    source = generated_c(PACKAGE)
    functions = bodies(source)
    aliases = dict(ALIAS.findall(source))
    def method(name):
        for pkg, owner, excluded in TYPES:
            match = re.search(rf"{pkg}{owner}\d+(\w+?)(?:_2einner)?(?:G|$)", name)
            if match and not any(skip in name for skip in excluded):
                return match.group(1)
        return None

    roots = [name for name in functions if method(name) is not None]
    found_names = {method(name) for name in roots}
    # Check the complete caller including inlined setters, reads and views.
    # Generic instantiations end in the payload's encoded type.
    live_edits = [
        name for name in functions
        if "27native__render__allocations11play__editsG" in name
    ]
    for payload in ("GiE", "GdE", "5SoundE", "6AccentE"):
        if not any(name.endswith(payload) for name in live_edits):
            sys.exit(f"{PACKAGE}: missing play_edits caller for {payload}")
    roots.extend(live_edits)
    rational_probes = [
        name for name in functions
        if name.endswith("27native__render__allocations15probe__rational")
    ]
    if len(rational_probes) != 1:
        sys.exit(f"{PACKAGE}: missing probe_rational caller")
    roots.extend(rational_probes)
    note_changes = [
        name for name in functions
        if name.endswith("27native__render__allocations13note__changes")
    ]
    if len(note_changes) != 1:
        sys.exit(f"{PACKAGE}: missing note_changes caller")
    roots.extend(note_changes)
    # `pow` allocates nothing, so the audit below lets it pass. A note's step
    # must not ask for one: on a single-precision FPU it is software floating
    # point. The probe's own detune asks for it before the render, so the program
    # has it under this name.
    if not any(POW in name for name in functions):
        sys.exit(f"{PACKAGE}: no math.pow in the program to tell a note change from")
    powers = sorted(
        name for name in reachable(functions, note_changes) if POW in name
    )
    if powers:
        sys.exit(f"{PACKAGE}: note_changes reaches {', '.join(powers)}")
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
    without_body = [m for m in METHODS if m not in found_names]
    if without_body:
        print("Methods missing or inlined in this probe include " + ", ".join(without_body))
    ok = audit(functions, aliases, roots, NON_ALLOCATING,
          f"{len(roots)} Track, Playhead, Cue, Clip, LoopView, StepView, "
          "Steps, Clock, play_edits, "
          "FractionalDelayLine, Adsr, Shape, Svf, Oscillator, PhaseStep, "
          "StepSmoother, Ramp, HitVoice, note_changes, Rhythm, RandomStream, "
          "Rational and Scale functions")
    sys.exit(0 if player() and ok else 1)


def player():
    source = generated_c(PLAYER)
    functions = bodies(source)
    roots = [name for name in functions if name.endswith(PLAYER_ROOT)]
    if len(roots) != 1:
        sys.exit(f"{PLAYER}: missing or ambiguous Player::process")
    # `tap_voices` has one function inside the other, and the inner one is the observer. The
    # outer one makes it, which shows in its body.
    observers = [
        name for name, body in functions.items()
        if VOICE_OBSERVER in name and VOICE_OBSERVER not in body
    ]
    if len(observers) != 1:
        sys.exit(f"{PLAYER}: missing or ambiguous observer of the voices")
    roots += observers
    given = {name: target for name, target in GIVEN.findall(source) if target in functions}
    return audit(functions, dict(ALIAS.findall(source)), roots,
                 NON_ALLOCATING | REFERENCE_COUNTS, "Player::process",
                 messages=False, given=given, indirect=PLAYER_INDIRECT, trusted=PLAYER_TRUSTED, required=PLAYER_REACHES)


def reachable(functions, roots):
    seen = set()
    pending = list(roots)
    while pending:
        name = pending.pop()
        if name in seen:
            continue
        seen.add(name)
        pending.extend(
            callee for callee in CALL.findall(functions[name]) if callee in functions
        )
    return seen


def audit(functions, aliases, roots, allowed, label, given={}, messages=True, indirect=(), trusted=(), required=()):
    """Whether nothing that `roots` reach can allocate. The functions of `indirect` may call
    one that they are given: one that the program names in a function that is reached is
    followed from there, by itself or by its name in `given`. Without `messages`, a literal
    that is printed before a panic does not count. What only a `trusted` pair of caller and callee reaches is not."""
    seen = set()
    pending = list(roots)
    offending = []
    while pending:
        name = pending.pop()
        if name in seen:
            continue
        seen.add(name)
        body = functions[name]
        if not messages:
            body = MESSAGE_BEFORE_PANIC.sub("", body)
        pending.extend(each for each in CLOSURE.findall(body) if each in functions)
        pending.extend(given[each] for each in re.findall(r"\w+_2eclo\w*", body) if each in given)
        if any(each in name for each in indirect):
            body = body.replace("->code(", "->")
        if "->code" in body or re.search(r"\(\*\w+\)\s*\(", body):
            offending.append(f"{name}: indirect call")
        for callee in CALL.findall(body):
            if any(a in name and b in callee for a, b in trusted):
                continue
            target = aliases.get(callee, callee)
            if callee in functions:
                pending.append(callee)
            elif target not in allowed and callee not in C_KEYWORDS:
                offending.append(f"{name}: {target}")
    for each in required:
        if not any(each in name for name in seen):
            offending.append(f"does not reach {each}")
    for call in sorted(set(offending)):
        print(f"  {call}")
    print(f"{label} ({len(seen)} reachable): {'may allocate' if offending else 'ok'}")
    return not offending


def score_kernel(path):
    with open(path) as generated:
        source = generated.read()
    functions = bodies(source)
    roots = [name for name in functions if name.endswith("4play8exercise")]
    if len(roots) != 1:
        sys.exit("missing or ambiguous native score probe")
    if not audit(functions, dict(ALIAS.findall(source)), roots,
                 NON_ALLOCATING | REFERENCE_COUNTS, "score kernel", messages=False, trusted=SCORE_TRUSTED):
        sys.exit(1)


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--score-kernel":
        score_kernel(sys.argv[2])
    else:
        main()
