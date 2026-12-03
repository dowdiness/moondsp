# Harmony vocabulary

`harmony` names chords structurally: pitch classes, chord qualities, chords,
keys and voicings. It is a leaf package with no DSP, hardware, browser or
scheduler detail. `pattern`'s chord notation (`Cmaj7`, `{60,64,67}`) parses
into the same qualities and voicings.

## Identity and voiced pitches are separate

A `Chord` is a harmonic identity: a root `PitchClass` and a `ChordQuality`. It
has no octave. A `Voicing` is the actual MIDI pitches to play and does not
remember which chord it came from. One chord has many voicings.

- Pitch classes are unspelled: C# and Db are both 1. Spelling belongs to
  notation.
- MIDI octaves start at octave -1, so C4 is middle C, MIDI 60.
- Voicings are strictly ascending MIDI pitches from 0 to 127; anything else
  raises `InvalidVoicing`.
- Scale degrees run from 1 to 7, in major or natural minor keys.

```mbt check
///|
test "one chord, two voicings" {
  let c_major = @harmony.Chord(@harmony.PitchClass(0), Major)
  let close = c_major.root_position(3)
  let open = @harmony.Voicing([48, 55, 64, 72])
  @debug.assert_eq(close.pitches(), [48, 52, 55])
  @debug.assert_eq(
    open.pitches().map(pitch => @harmony.PitchClass(pitch)),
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
  try chord.root_position(self.octave) catch {
    @harmony.InvalidVoicing => None
  } noraise {
    voicing => Some(voicing.pitches())
  }
}

///|
test "chord buttons follow the key" {
  let c_major = @harmony.Key(@harmony.PitchClass(0), Major)
  let buttons = { key: c_major, octave: 4, }
  @debug.assert_eq(buttons.press(4), Some([67, 71, 74, 77]))
  @debug.assert_eq(buttons.press(6), Some([71, 74, 77, 81]))
  @debug.assert_eq(buttons.press(7), None)
  let d_major = @harmony.Key(c_major.tonic.transpose(2), Major)
  @debug.assert_eq(
    { ..buttons, key: d_major, }.press(0),
    Some([62, 66, 69, 73]),
  )
  @debug.assert_eq({ ..buttons, octave: 9, }.press(0), None)
}
```
