# Harmony vocabulary

`harmony` names chords structurally: pitch classes, chord qualities, chords,
keys, scales and voicings. `pattern`'s chord notation (`Cmaj7`, `{60,64,67}`) parses
into the same qualities and voicings.

## Identity and voiced pitches are separate

A `Chord` is a harmonic identity: a root `PitchClass` and a `ChordQuality`. It
has no octave. A `Voicing` is the actual MIDI pitches to play and does not
remember which chord it came from. One chord has many voicings.

- Pitch classes are unspelled: C# and Db are both 1. Spelling belongs to
  notation.
- MIDI octaves start at octave -1, so C4 is middle C, MIDI 60.
- Scale degrees run from 1 to 7, in major or natural minor keys.

```mbt check
///|
test "one chord, two voicings" {
  let c_major = @harmony.Chord(@harmony.PitchClass(0), Major)
  let close = c_major.root_position(octave=3)
  let open = @harmony.Voicing(
    [48, 55, 64, 72].map(pitch => @pitch.MidiNote(pitch)),
  )
  @debug.assert_eq(close.pitches().map(pitch => pitch.number), [48, 52, 55])
  @debug.assert_eq(
    open.pitches().map(pitch => @harmony.PitchClass::of_note(pitch)),
    [0, 7, 4, 0].map(semitone => @harmony.PitchClass(semitone)),
  )
}
```

## A chord-button consumer

Chord buttons choose a degree of the current key and play its seventh chord,
without formatting and reparsing chord names. Changing key moves every button.

```mbt check
///|
struct ChordButtons {
  key : @harmony.Key
  octave : Int32
}

///|
/// Button 0 plays the tonic. `None` means there is no such button, or its
/// chord does not fit in the MIDI range at this octave.
fn ChordButtons::press(self : ChordButtons, button : Int32) -> Array[Int32]? {
  guard self.key.seventh(button + 1) is Some(chord) else { return None }
  try chord.root_position(octave=self.octave) catch {
    @harmony.InvalidVoicing => None
  } noraise {
    voicing => Some(voicing.pitches().map(pitch => pitch.number))
  }
}

///|
test "chord buttons follow the key" {
  let c_major = @harmony.Key(@harmony.PitchClass(0), Major)
  let buttons = { key: c_major, octave: 4, }
  @debug.assert_eq(buttons.press(4), Some([67, 71, 74, 77]))
  @debug.assert_eq(buttons.press(6), Some([71, 74, 77, 81]))
  @debug.assert_eq(buttons.press(7), None)
  let d_major = @harmony.Key(c_major.tonic.transpose(@pitch.Interval(2)), Major)
  @debug.assert_eq(
    { ..buttons, key: d_major, }.press(0),
    Some([62, 66, 69, 73]),
  )
  @debug.assert_eq({ ..buttons, octave: 9, }.press(0), None)
}
```

## Pads that stay in a scale

A `Scale` turns a row of pads into notes that cannot be wrong. Its degrees are
those of a `Key`, 1 for the root, and go on into the octaves on both sides.
`Scale::quantize` moves any other note to the nearest tone, the lower one when
two are equally near. Neither allocates, so a pad's press may call them.

```mbt check
///|
test "eight pads in A minor pentatonic" {
  let scale : @harmony.Scale = MinorPentatonic
  let a3 = @pitch.MidiNote(57)
  let pads = [
    for pad in Int32::until(0, 8) => scale.degree_to_midi(a3, pad + 1).number
  ]
  @debug.assert_eq(pads, [57, 60, 62, 64, 67, 69, 72, 74])
  // A keyboard's B3 is not in the scale: C4 is a semitone away, A3 two.
  let a = @harmony.PitchClass::of_note(a3)
  @debug.assert_eq(scale.quantize(a, @pitch.MidiNote(59)).number, 60)
}
```

## Voicings and voice leading

`Chord::voicings` lists the voicings of a chord in a `PitchRange`, with an
optional bass tone (an inversion), an optional omitted tone, and spacing:
`Close`, or `Drop2`, which drops the second-highest tone an octave and opens a
triad. Every other chord tone sounds exactly once. A range too narrow for the
chord has no voicing. A bass or omission that is not a chord tone, a bass
that is also omitted, or `Drop2` with fewer than three sounding tones raises
`VoicingRequestError`.

`Voicing::transition_to` plans the move from one voicing to another as a
`Keep`, `Move`, `Add` or `Remove` per voice. Common tones are kept, as many
voices as possible continue, and the rest pair up with the least semitone
displacement. `Voicing::lead_to` picks the candidate a caller-supplied `cost`
ranks lowest, by default the displacement. A cost can also count moved,
added or removed voices from the plan's moves. No cost is a measure of
musical quality; costs are policies to compare by ear. Timing, glides and
note lifecycle belong to the player.

### Comparing strategies by ear

This consumer voices C, Am, F, G7 four ways and writes each as Mini
pitch sets. [`examples/voice-leading-ab.mini`](https://github.com/dowdiness/moondsp/blob/main/examples/voice-leading-ab.mini)
plays them one after another, so the strategies can be heard back to back.

D is the recommended starting point for a chord instrument: the root in a
low bass register, with the voices above it closely voiced and led with the
least movement. In a listening comparison, A sounded like blocks shifting,
B like a floating colour over a nearly fixed bass, C like playing a song,
and D best kept B's smooth upper voices while its bass made the progression
clear. That is one listener's judgement, not a rule: D moves more than B, so
displacement alone would not have chosen it.

```mbt check
///|
/// Each chord voiced by `choose` from the previous voicing.
fn progression(
  start : @harmony.Voicing,
  chords : Array[@harmony.Chord],
  choose : (@harmony.Voicing, @harmony.Chord) -> @harmony.Voicing raise,
) -> Array[@harmony.Voicing] raise {
  let voiced = [start]
  for chord in chords {
    voiced.push(choose(voiced[voiced.length() - 1], chord))
  }
  voiced
}

///|
fn mini(voicings : Array[@harmony.Voicing]) -> String {
  voicings
  .map(v => {
    "{" + v.pitches().map(pitch => pitch.number.to_string()).join(",") + "}"
  })
  .join(" ")
}

///|
/// Semitones, plus two per moved voice, so common tones are worth keeping.
fn common_tones(transition : @harmony.Transition) -> Int32 {
  transition.displacement +
  2 * transition.moves.filter(step => step is Move(_, _)).length()
}

///|
fn total_displacement(voicings : Array[@harmony.Voicing]) -> Int32 {
  let mut total = 0
  for i in 1..<voicings.length() {
    total += voicings[i - 1].transition_to(voicings[i]).displacement
  }
  total
}

///|
test "four strategies for C Am F G7" {
  let root = @harmony.PitchClass(0)
  let c4 = @harmony.Chord(root, Major).root_position(octave=4)
  let rest = [
    @harmony.Chord(root.transpose(@pitch.Interval(9)), Minor),
    @harmony.Chord(root.transpose(@pitch.Interval(5)), Major),
    @harmony.Chord(root.transpose(@pitch.Interval(7)), Dominant7),
  ]
  // A: every chord in root position from the octave below C4.
  let parallel = progression(c4, rest, (_, chord) => {
    chord.root_position(octave=3)
  })
  // B: the nearest close voicing in a two-octave window.
  let nearest = progression(c4, rest, (from, chord) => {
    from
    .lead_to(
      chord.voicings(
        @harmony.PitchRange(@pitch.MidiNote(52), @pitch.MidiNote(76)),
      ),
    )
    .unwrap().target
  })
  // C: open drop-2 voicings with the bass on the root, preferring common
  // tones; it starts from C's own drop-2 voicing.
  let open_start = @harmony.Voicing(
    [48, 55, 64].map(pitch => @pitch.MidiNote(pitch)),
  )
  let open = progression(open_start, rest, (from, chord) => {
    let candidates = chord.voicings(
      @harmony.PitchRange(@pitch.MidiNote(36), @pitch.MidiNote(76)),
      bass=chord.root,
      spacing=Drop2,
    )
    from.lead_to(candidates, cost=common_tones).unwrap().target
  })
  @debug.assert_eq(
    mini(parallel),
    "{60,64,67} {57,60,64} {53,57,60} {55,59,62,65}",
  )
  @debug.assert_eq(
    mini(nearest),
    "{60,64,67} {60,64,69} {60,65,69} {59,62,65,67}",
  )
  @debug.assert_eq(mini(open), "{48,55,64} {45,52,60} {41,48,57} {43,50,53,59}")
  // D, recommended: the root in the bass register under B's nearest close
  // voices.
  let split_start = @harmony.Voicing([@pitch.MidiNote(36), ..c4.pitches()])
  let split = progression(split_start, rest, (from, chord) => {
    let upper = @harmony.Voicing(from.pitches()[1:])
    let led = upper.lead_to(
      chord.voicings(
        @harmony.PitchRange(@pitch.MidiNote(52), @pitch.MidiNote(76)),
      ),
    )
    @harmony.Voicing(
      [
        @pitch.MidiNote(chord.root.semitone + 36),
        ..led.unwrap().target.pitches(),
      ],
    )
  })
  @debug.assert_eq(
    mini(split),
    "{36,60,64,67} {45,60,64,69} {41,60,65,69} {43,59,62,65,67}",
  )
  // B moves least. A and C move as far, but C keeps a root bass under open
  // spacing, and D pays for its moving bass; which sounds better is for the
  // listener.
  @debug.assert_eq([parallel, nearest, open, split].map(total_displacement), [
    27, 6, 27, 21,
  ])
}
```

## Arpeggio indexing, basslines, and rootless voicings

- `Voicing::at_wrapped(index)` indexes into an ascending voicing with Euclidean
  octave wrapping: `0..len-1` selects directly, indices `>= len` wrap upward by
  octaves, and negative indices wrap downward (`-1` is the highest voice one
  octave below, preserving strict monotonicity and `at_wrapped(k + len) ==
  at_wrapped(k) + 12`).
- `plan_bassline(steps, range~)` places each step's effective bass
  (slash bass > chord root > explicit lowest pitch) in `range` (default
  `E1..G2`) by greedy nearest-octave selection. Non-chord-tone slash clichés
  such as `C/B` resolve directly without conflicting with upper-voicing rules.
- `BassConstraint::Rootless` omits the chord root from upper voicings when four
  or more chord tones are present, protects triads from collapsing, and drops
  slash-bass tones from the upper structure so a dedicated bass part carries
  them.

```mbt check
///|
test "rootless upper voicings, wrapped arp indexing, and slash bassline" {
  let steps : Array[@harmony.HarmonicStep] = [
    Named(@harmony.Chord::parse("Cm9")),
    Named(@harmony.Chord::parse("C/B")),
    Named(@harmony.Chord::parse("Am")),
    Named(@harmony.Chord::parse("Am/G")),
  ]
  let upper_range = @harmony.PitchRange(
    @pitch.MidiNote(52),
    @pitch.MidiNote(76),
  )
  let (voicings, _) = @harmony.plan_progression(
    steps,
    @harmony.VoicingConstraints(range=upper_range, bass=Rootless),
    Nearest,
  )
  // Cm9 drops root C (4 tones); C/B keeps upper C triad (3 tones).
  assert_eq(voicings[0].pitches().length(), 4)
  assert_eq(voicings[1].pitches().length(), 3)

  // Euclidean wrapping: -1 wraps an octave down from the top voice, 3 wraps an octave up.
  let c_triad = @harmony.Voicing([60, 64, 67].map(p => @pitch.MidiNote(p)))
  @debug.assert_eq(
    [-1, 0, 1, 2, 3].map(i => c_triad.at_wrapped(i).unwrap().number),
    [55, 60, 64, 67, 72],
  )

  // Smooth bassline in default E1..G2 register.
  let bass = @harmony.plan_bassline(steps)
  @debug.assert_eq(bass.map(n => n.number), [36, 35, 33, 31])
}
```
