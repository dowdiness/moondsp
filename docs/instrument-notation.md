# Instrument notation

A score can define its own instruments. They are written above it, in the same
text, and are then played by their names like any other sound:

```text
instrument beep {
  output 0.4 * sine(note.pitch) * decay(400ms);
}

note("a4 ~ e5 a5").s("beep").gain("0.6 0.3")
```

`moondsp check` and `moondsp render` read this:

```sh
moondsp render examples/instruments/five.mini --out five.wav
```

The browser editor does not read it yet.

## What an instrument is

An `instrument` says what one note sounds like. It is computed for each note
apart, so notes can overlap. `let` names a value, and `output` comes last and is
what is heard. A name can be used only below the line that defines it. `//` and
`/* */` are comments.

`s("beep")` plays C4, and `note("...")` chooses the pitch. An instrument needs a
name that no other instrument of the text and no sample of your own has. With the
name of a built-in sound, the score plays yours. That includes `triangle`, which
a `note` without `.s` plays, and `bd`, which turns down what has `.duck`.

Most of the built-in instruments are written this way too. Copy one from
[`written.mbt`](../score/sound/written.mbt), from `{` to `}` and without the `#|`.
Put `instrument` and a name before it, and change it. `strings` and `brass` also
need the process `wide_saw`, copied from the same file to a place above them.

Mini's `.gain`, `.pan`, `.lpf`, `.hpf`, `.room`, `.delay`, `.duck` and
`.transpose` work on every instrument, and none of them is written in it.
`.gate` changes how long the note is held. The methods that shape a built-in
sound or a sample, such as `.attack`, `.release`, `.hold` and `.speed`, do
nothing: an instrument writes its own levels.

A sound has to stop. It does when all of it is multiplied by `decay`, `adsr` or
`note.held`. Anything else is refused.

## The note

| | |
|---|---|
| `note.pitch` | its pitch in hertz |
| `note.held` | 1 for as long as the note is held, then 0 |

## Ready parts

| Part | Gives |
|---|---|
| `sine(pitch, bend = 0)`, also `saw`, `square` and `triangle` | a wave from -1 to 1. `bend` shifts its place, in turns, so another wave can bend it |
| `noise()` | noise from -1 to 1. Every note has the same, and two in one instrument differ |
| `decay(time)` | a level that starts at 1 and is 0 after `time`, also when the note is shorter |
| `adsr(attack, decay, sustain, release)` | a level that rises to 1, falls to `sustain` while the note is held, then to 0. The others are times |
| `lowpass(signal, cutoff, q = 0.707)`, also `highpass` and `bandpass` | the filters |

Values can be given by name: `adsr(20ms, 100ms, sustain: 0.6, release: 300ms)`.
Any pitch, `bend`, `signal` and `cutoff` can move. Times, `sustain` and `q` are
numbers that stay the same.

Times are from 0 to an hour, `sustain` is from 0 to 1 and `q` from 0.0001 to
1000. A cutoff outside 10 Hz to 0.49 of the sample rate plays at the nearest end.
A filter goes on after the envelopes have ended, for longer the higher its `q`
is, and the voice stays in use until it is quiet.

Each time a part is written it is a separate one. Use `let` to use one twice.

## Numbers and signs

`+ - * /` and brackets. Nothing can be divided by a value that moves. `hz`,
`s` and `ms` may follow a number. They are for the reader: a pitch without a unit
is in hertz and a time in seconds, and `decay(2hz)` is `decay(2s)`.

## Making a part

A `process` is a calculation with a name, for the instruments and processes below
it:

```text
process wide_saw(pitch, apart = 0.004) {
  output 0.5 * (saw(pitch) + saw(pitch * (1 + apart)));
}
```

It cannot read `note`, so its params show what has to be given to it. A process
may take the name of a ready part and replaces it below that line.

## Limits

- An instrument plays 12 notes at once. One more takes the voice of an older one.
- A text defines at most 33 instruments.
- A score has at most 8192 characters, and its instruments count.
- The instruments of a text take at most 4096 steps to write out. Each number,
  name, call and calculation is one, again each time its process is called. A few
  lines that call each other in doubles would otherwise take for ever to read.
- Values are nested less than 128 deep, counted in the same way.

## From MoonBit

```moonbit nocheck
let { score, sounds } = @instrument.read(text, @sounds.standard())
let input = @mini.PlaybackInput::text(score, catalog=sounds.catalog())
let audio = @render.audio(input, sounds~)
```

`read` replaces the instruments with spaces, so a mistake in the score is
reported where it is in the text. Why it is built this way is in
[ADR-0053](decisions/0053-instruments-are-written-above-the-score.md).
