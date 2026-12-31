# Sound notation

A score can define its own sounds. They are written above it, in the same text,
and in the way that Mini is written. Then the score plays them by name:

```mini
sound beep(pitch) {
  output 0.4 * sine(pitch) * decay(0.4);
}

note("a4 ~ e5 a5").s("beep").gain("0.6 0.3")
```

The browser editor plays this, and changes it while it plays. The `moondsp` command does too:

```sh
moondsp examples/instruments/five.mini -o five.wav
```

A sound that is changed while the score plays is heard from its next note on. While there is
a mistake in the text, the last one without a mistake plays on.

A mistake in a sound is told as soon as it is written, also while nothing uses the sound.
Only what depends on the value of an input is told where the sound is used, as in
`sound part(signal, x) { output signal / x; }`, where `x` may be 0.

## A sound

A `sound` has a name, inputs in brackets, and lines between `{` and `}`. `let`
names a value, and `output` comes last and is what is heard. A name can be used
only below the line that defines it. `//` and `/* */` are comments. All times are in seconds and
all pitches in hertz.

A sound is computed for each note apart, so notes can overlap. `s("beep")` plays C4,
and `note("...")` chooses the pitch.

A sound needs a name that no other sound of the text and no sample of your own
has. With the name of a built-in sound, the score plays yours. That includes
`bd`, which turns down what has `.duck`, and `triangle`, which a `note` without
`.s` plays, unless yours is only a part for other sounds.

Most of the built-in sounds are written this way too. Copy one from
[`written.mbt`](../palette/written.mbt), without the `#|`, and change it.
`strings` and `brass` also need `wide_saw`, from the same file, above them.

## Inputs

An input has a name, and may have a value of its own. The score gives another one
with a method of that name, as a number, a pattern or a signal:

```mini
sound pluck_bass(pitch, open = 900, fall = 0.3) {
  output 0.4 * saw(pitch).lpf(open) * decay(fall);
}

note("c2 c2 eb2 g1").s("pluck_bass").open("400 2000").fall(0.2)
```

Three names are special:

| Input | |
|---|---|
| `pitch` | the pitch of the note, as `.vib` moves it. `pitch = 65` also says what `s("...")` plays |
| `envelope` | may be a shape, which the score can change (below) |
| `signal` | what stands before the dot, for a sound that is a part of others |

On your sound, its inputs come before the methods of Mini. A sound with an input
`room` takes `.room(0.4)` for itself, and on all others `.room` is what it always
is. If a pattern has both, as in `s("mine organ").room(0.4)`, the score is refused:
write it on each of them. An input cannot be called `s`, `sound`, `let`, `output` or
like a part of a shape.

It follows the score while the note sounds. If an input is given twice, the later
one holds.

The value that an input has by itself is a number or a shape, and a shape can use
the inputs before it: `sound hit(pitch, fall = 0.3, swell = decay(fall))`. The score
sets the numbers, here `.fall(0.1)`, and the parts of one shape, that of `envelope`.

A score can play a sound when each of its inputs, except `pitch`, has a value of
its own. The others are parts for other sounds.

## Shapes

A shape says how a value moves within a note. Its parts are written one after
another, each at most once:

<!-- LIVE_SHAPES_START -->
<dl>
  <dt>attack(seconds)</dt><dd>the time in which it rises to 1. Without it, it starts at 1</dd>
  <dt>hold(seconds)</dt><dd>how long it stays at 1</dd>
  <dt>decay(seconds)</dt><dd>the time of the fall, fast and then slower, as of a struck thing</dd>
  <dt>sustain(level)</dt><dd>where the fall ends, from 0 to 1. Without it, that is 0. Without a <code>decay</code>, where it rises to</dd>
  <dt>release(seconds)</dt><dd>the time in which it goes to 0 when the note is over</dd>
</dl>
<!-- LIVE_SHAPES_END -->

```text
attack(0.01).decay(0.2).sustain(0.5).release(0.6)   // keys
decay(0.4)                                          // struck: the length of the note changes nothing
attack(0.3).release(0.8)                            // breath: held as long as the note
attack(0.01).hold(0.1).release(0.2)                 // always 0.31 seconds
```

In a sound, a shape stands where a value stands: `sine(pitch) * decay(0.4)`.

A sound that nothing brings to an end stops with its note. `output sine(pitch);`
is let go within 5 ms, so that it does not click. That is also so for
`decay(1).sustain(rest)` with an input `rest`, whatever its value is: give it a
`release`.

## The envelope

With an input `envelope`, a sound says what shape it has by itself, and the score can
change each part of it, with the same words:

```mini
sound keys(pitch, envelope = attack(0.005).decay(0.3).sustain(0.4).release(0.2)) {
  output 0.3 * saw(pitch).lpf(300 + 3000 * envelope) * envelope;
}

note("e4 g4 a4 b4").s("keys").decay("0.1 0.1 0.1 0.6").release(1)
```

- `.attack`, `.hold`, `.decay`, `.sustain` and `.release` take a number, a pattern or
  a signal, as `.gain` does. The sound keeps the parts that the score does not write.
- `.decay` falls to the `sustain` of the score, or else to that of the sound, or else
  to 0. So `.decay(0.1)` makes a short, struck note of a held one. A sustain of 1 in
  the sound counts as none.
- They are chosen when a note starts, and the note keeps them. For a loudness that
  moves, use `.gain(tri)`.
- A note with a `hold` lasts at least for its `attack` and `hold`, also under
  `.gate(0)`, which is silent without one. Without a `decay` it ends after them, however
  long its gate is.

The `envelope` of a sound that a note plays is made of numbers, without inputs.

They do the same on `epiano`, `organ`, `strings`, `brass`, `flute`, `lead`, `sub`
and `acid`. On samples and on the other built-in sounds that have an envelope, `.hold`
takes the place of `decay` and `sustain`. Sounds without one that a score can change,
such as `marimba`, refuse all five, whether `.s` is written before them or after.

Mini's `.gain`, `.pan`, `.lpf`, `.hpf`, `.room`, `.delay`, `.duck`, `.transpose`
and `.gate` work on every sound, and none of them is written in it. `.speed` and
the other methods for samples do nothing.

## Ready parts

<!-- LIVE_PARTS_START -->
<dl>
  <dt>sine(pitch, bend = 0), also saw, square and tri</dt><dd>a wave from -1 to 1. <code>bend</code> shifts its place, in turns, so another wave can bend it</dd>
  <dt>noise()</dt><dd>noise from -1 to 1. Every note has the same, and two in one sound differ</dd>
  <dt>.lpf(cutoff, q = 0.707), also .hpf and .bpf</dt><dd>what stands before the dot, through a filter</dd>
  <dt>.gain(amount)</dt><dd>what stands before the dot, times <code>amount</code></dd>
  <dt>max(a, b), also min</dt><dd>the larger of two values at each moment, or the smaller</dd>
  <dt>.ago(time)</dt><dd>what stands before the dot, as it was <code>time</code> seconds ago</dd>
  <dt>.comb(pitch, decay = 1, damp = 0.5)</dt><dd>what stands before the dot, again after each turn of <code>pitch</code>, as in a string. It rings for <code>decay</code> seconds, and more <code>damp</code>, from 0 to 1, is darker</dd>
  <dt>.warm(amount)</dt><dd>what stands before the dot, with what is loud in it rounded. More is rounder and louder</dd>
  <dt>.fold(amount)</dt><dd>what stands before the dot, with what is loud in it turned back, again and again</dd>
  <dt>.crush(bits)</dt><dd>what stands before the dot, rounded to steps of loudness. Fewer bits are rougher</dd>
  <dt>.rate(hertz)</dt><dd>what stands before the dot, taken so many times a second, each value held until the next</dd>
</dl>
<!-- LIVE_PARTS_END -->

`sawtooth` and `triangle` are other names of `saw` and `tri`.

Any pitch, `bend`, `cutoff` and `amount` can move. Each part of a shape and `q`
is a number or an input as it is, not something that is calculated from one. Times
are from 0 to an hour and `q` from 0.0001 to 1000. A number that a part cannot take is refused: a cutoff is 10 or more, and an
amount of `warm` from 0 to 100. What moves is held at the nearest end, and so is a cutoff above 0.49 of the sample rate. A filter
goes on after the shapes have ended, for longer the higher its `q` is, and the
voice stays in use until it is quiet.

Each time a part is written it is a separate one. Use `let` to use one twice.

Numbers are written as in Mini, also `.5`. `+ - * /` and brackets calculate.

## Divide, max and min

`max(a, b)` is the larger of two values at each moment, and `min(a, b)` the smaller. Both values can move:

- `max(x, 0.25)` never goes below 0.25, and `min(x, 1)` never above 1. `min(max(x, -1), 1)` keeps `x` between them.
- `max(x, -x)` is how far `x` is from 0. Through a slow filter that is how loud it is.

What is divided by its own loudness is always about as loud:

```mini
sound even(signal) {
  let loudness = max(signal, -signal).lpf(10);
  output 0.3 * signal / max(loudness, 0.25);
}

note("[a3,e4] c4 [g3,d4] b3").s("marimba").gain("1 0.3").even()
```

- **A divisor that can come to 0 is refused**, as nobody can say how loud that gets. `1 / decay(1)` ends at 0, and an input can
  be anything. Say how low it goes: `1 / max(decay(1), 0.01)`. A value like `2 + sine(1)`, which goes from 1 to 3, needs
  nothing. It has to stay 0.001 or more away from 0.
- **That number is also how much louder it can get.** Over 0.25 nothing gets more than 4 times as loud. It counts most where a
  note starts: `loudness` is still near 0 there. With 0.01 the start can be 100 times as loud.
- `1 / pitch` is the time of one turn: `x.ago(0.2 / max(pitch, 20))` is `x` a fifth of a turn ago. The 20 says that a turn is
  never longer than a twentieth of a second.
- They are exact, as `+` is. So a hard edge at a high pitch has tones that belong to no pitch: for a loud sound with
  round edges take `.warm`.
- `max` and `min` stand alone, as `sine(pitch)` does: `max(x, 1)` and not `x.max(1)`.

[`loudness.mini`](../examples/instruments/loudness.mini) has an even marimba, a plucked string, a pulse and a hollow bell.

## Warm and fold

Both bend a wave, which gives it overtones that it did not have. `warm` is a tube or a tape,
and `fold` rings like metal:

```mini
sound bass(pitch, drive = 2) {
  output 0.4 * sine(pitch).warm(drive) * decay(0.6);
}

sound bell(pitch) {
  output 0.3 * sine(pitch).fold(1 + 4 * decay(0.3)) * decay(1.5);
}

stack(note("c2 c2 eb2 g1").s("bass").drive("1 4"), note("g4 ~ c5 ~").s("bell"))
```

- **What is loud bends more.** Full scale is 1, as of `sine(pitch)`. `(0.1 * sine(pitch)).fold(2)` hardly
  bends. So bend first, and make it quiet after.
- **`warm` keeps full scale where it is and lifts what is quiet**, by up to `sqrt(1 + amount * amount)`:
  2.2 times with 2, and 10 times with 10.
- **`fold` has full scale at the top with 1, back at 0 with 2, and at -1 with 3**, and so on. What is quiet
  gets louder by up to 1.57 times the amount, from an amount of 1 on.
- An amount goes from 0 to 100 and can move at every sample. One that moves out of that counts as the nearest end. A written 0
  does nothing at all.
- A sum bends as a whole: `(sine(pitch) + sine(pitch * 1.5)).warm(3)` has tones that
  neither has alone. Bend each apart to keep a chord clean.
- `sine` and `tri` get brighter. A `saw` is bright already, and gets fuller instead.
- **In a loop it counts how much louder a bend makes what is quiet.** `0.8 * self.ago(0.25).warm(2)` comes back
  1.8 times as loud, not 0.8 times, until it is held at one level. For an echo that dies away,
  write `0.36 * self.ago(0.25).warm(2)`, or bend outside of the loop.
- What is bent comes half a sample later, and loses 2 dB at 10 kHz, also where a moving amount comes to 0.
  Only a loop as short as one turn of a pitch hears that: `self.ago(1 / 440).warm(1)` is 8 hundredths of a semitone flat,
  and at 1760 Hz 31.
- High notes with a large amount still have some tones that belong to no pitch. Take
  less for them, or a filter before it.

### Drive a filter

A filter with a high `q` gets loud where it resonates. `warm` after it holds that near full scale, and makes it growl:

```mini
sound acid(pitch, open = 1500, drive = 3) {
  output 0.3 * (0.5 * saw(pitch)).lpf(200 + open * decay(0.25), 14).warm(drive) * decay(0.4);
}

note("a1 a1 a2 a1 c2 a1 c3 g1").s("acid").open("800 3000").drive("0.5 3")
```

- **More drive is rougher and more even**: what is quiet comes up, and the resonance does not get much louder.
- `.warm` before the filter is another sound: the filter takes the new overtones away again, and its resonance stays loud.
- Bend before the shape, as here, so that a note keeps its colour while it fades. After it, a note gets cleaner as it fades.

## Strings and boxes

`comb` gives back what goes in after each turn of its pitch, again and again, a little quieter and darker.
A short noise becomes a plucked string:

```mini
sound string(pitch, ring = 2, soft = 0.5) {
  output (noise().lpf(3000) * decay(0.01)).comb(pitch, ring, soft);
}

note("e2 b2 e3 g3 b3 e4").s("string").ring("3 1").vib(0.2)
```

- **`decay` is how long it takes to fall by 60 dB**, from 0 to 30 seconds. High notes fall faster, as on a real string: with 2
  seconds, A4 rings for 1.9 and A5 for 1.2. Overtones fall faster than the pitch, and more so with more `damp`.
- **It is in tune at every pitch** from 20 Hz to a quarter of the sample rate. A string written as
  `self.ago(1 / max(pitch, 20)).lpf(6000)` is not: the filter makes each turn longer, by a quarter of a semitone at A4.
- **What goes in decides the rest.** Softer noise is a softer finger. Without what stood there a fifth of a turn before,
  `x - x.ago(0.2 / max(pitch, 20))`, the string is plucked at a fifth of its length.
- **A pitch that is no note is a box or a pipe**: `knock.comb(185, 0.2, 1)` is a small one of wood.
- A short noise is quiet after a filter, so a string may need to be made louder at the end.

[`plucked.mini`](../examples/instruments/plucked.mini) has a steel guitar and a kalimba.

## Crush and rate

An old sampler or game console has few bits and a low rate. Each is a word of its own:

```text
sound chip(pitch, bits = 4) {
  output 0.25 * tri(pitch).crush(bits) * decay(0.4);
}

sound radio(pitch, hertz = 6000) {
  output 0.3 * (saw(pitch) + saw(pitch * 1.005)).lpf(3000).rate(hertz) * attack(0.01).release(0.2);
}

sound robot(pitch) {
  output 0.2 * square(pitch).lpf(1200 + 1000 * noise().rate(8), 4) * decay(1);
}

stack(
  note("a4 c5 e5 g5").s("chip").bits("3 5"),
  note("a2 e2").s("radio").hertz("9000 2500"),
  note("a3").s("robot")
)
```

- **`crush` has `2 ^ (bits - 1)` steps between 0 and 1**: 8 with 4 bits, 32 with 6. What is below half a step
  is silent, so a fall ends early. Put the shape after it to keep its end, as `chip` does.
- Bits go from 1 to 24, need not be whole and can move. **More bits are cleaner**, and a written 24 does nothing at all.
- **`rate` adds tones around its hertz and their multiples**, a pitch above and a pitch below each. Those below
  move against the pitch, as of a radio that is badly tuned. A `.lpf` before it makes them fewer, and one after it softens the steps.
- A rate goes from 0.1 to the sample rate, need not divide it, and can move.
- **A slow rate makes steps of anything**: `noise().rate(8)` is a new random value eight times a second, for a
  cutoff or a pitch, as in `robot`. The first is there when the note starts.
- **In a loop, steps can hold on to the end of an echo.** What is half a step becomes a whole one, so with more than
  0.5, as in `0.6 * self.ago(0.3).crush(4)`, the last steps can stay until the note is over, and
  then fade. A loop with a `rate` and a filter fades after the note too.
- Like `warm`, both come half a sample later, and `crush` loses 2 dB at 10 kHz.

## The past

`x.ago(0.3)` is `x` as it was 0.3 seconds ago. `self` is all that the sound gives in
which it is written, so `self.ago(0.3)` hears itself, again and again. This is an echo:

```text
sound drop(pitch) {
  output 0.5 * sine(pitch) * decay(0.15) + 0.6 * self.ago(0.3).lpf(1500);
}
```

- The times are exact to the sample, and one that falls between two is read between them.
- A time can move, which bends the pitch: `saw(pitch).ago(0.01 + 0.004 * sine(0.5))`. One
  that jumps fades to its new place in 10 ms.
- The text has to say how long a time that moves can get. If it does not, as for `2 * time` with a `time` that the
  score sets, limit it: `min(2 * time, 0.5)`.
- `self` always needs a time, since a sound cannot be made of what it is just now.
  The shortest is one sample.
- A loop that can get louder and louder, as with `1.2 * self.ago(0.3)`, is turned down
  to stay at one level, and fades out after the note, by 10 dB a second. One that surely gets
  weaker at each turn is never turned down. Its end takes at most 100 seconds. Nobody can
  be sure of a loop whose level a score sets, or of one with a filter in which a cutoff, a
  `q` or a time moves or is set by a score, of one in which `max` or `min` has two pasts, or of one that divides by its own past.
- The note rings until its past is silent. If its own sound does not end by itself, as
  `sine(pitch)` without a shape, it stops with the note, and its echoes with it.

Each note has its own past. For one echo that all notes of a phrase share, write it
after the phrase.

## After a phrase

A sound with an input `signal` can stand after a phrase, as a method. All notes of
the phrase, chords too, go through it together:

```mini
sound echo(signal, time, level = 0.6) {
  output signal + level * self.ago(time).lpf(1500);
}

sound crunch(signal, amount = 0.8) {
  output signal - amount * signal * signal * signal;
}

note("e4 ~ b4 g4 ~ ~ ~ ~").s("marimba").crunch().echo(0.3)
```

[`echoes.mini`](../examples/instruments/echoes.mini) has more of them. The values in the
brackets are in the order of the inputs, without `signal`. Each is a number, a pattern or a
signal, as in `.echo("0.3 0.15", sine.range(0.2, 0.7))`. An input that has a value of its own can
be left out from the end, and has that value while a pattern rests.

- **Each time it is written it is one effect**, with a past of its own.
  `stack(a, b).echo(0.3)` is one echo, and `stack(a.echo(0.3), b.echo(0.3))` are two.
- **Effects are heard in the order in which they are written.** `.crunch().echo(0.3)`
  echoes what is bent, and `.echo(0.3).crunch()` bends the echo.
- **A method about notes reaches the notes, wherever it stands.** These are `.s`,
  `.transpose`, the parts of the envelope, `.gate`, the methods for samples and the inputs of
  the sound that plays. `x.echo(0.3).transpose(3)` is `x.transpose(3).echo(0.3)`.
- **A method about sound acts on what stands before it.** These are `.gain`, `.pan`, `.lpf`,
  `.hpf`, `.room`, `.delay`, `.duck`, `.fadeIn` and `.fadeOut`. Before the first effect they are about
  each note, and after it about the whole, tail included. `.gain("1 0.2").echo(0.3)` makes the
  second note quiet, and the first goes on in its echo. `.echo(0.3).gain("1 0.2")` makes all quiet
  while the second step lasts, the echo of the first note too. `.fadeOut(4)` after an echo
  fades the echo as well. `.pan` and `.jux` after an effect turn down the far ear and leave the near
  one as it is. Before it they move each note from ear to ear, which is up to 3 dB louder at a side.
- **An effect hears the room and the delay before it.** `.room(0.5).crunch()` bends the room too,
  and `.crunch().room(0.5)` puts what is bent into a clean room. For this the effect has a room or a
  delay of its own, which sounds like the one that the rest of the score shares. The `delay(...)` and
  the `bpm(...)` of the score set it too. An effect that only adds and scales, as an echo does,
  sounds the same either way.
- **A method about time moves patterns and not the seconds.** `x.echo(0.3).fast(2)`
  plays twice as many notes, and the echo stays at 0.3 seconds. The steps of a pattern in the
  brackets move as those of a `.gain` do.
- **In `.every`, an echo rings on.** `x.every(2, echo(0.3))` gives it the notes of every
  other cycle, and the others hear its end. It keeps the values that it had.
- **Both sides of `.jux`, and a copy that sounds different, have an effect of their own.** In
  `x.echo(0.3).off(1/8, transpose(7))` the copy is more notes for the same echo. In
  `x.echo(0.3).off(1/8, gain(0.4))` it is another sound as a whole, so there are two echoes.
- **A shape starts again from 0 with each note** that goes through the effect, once for a chord, and
  its note is over when the last of them is. So `signal * attack(0.2)` swells with each note, and
  cuts what still sounds of the notes before, which can click. With
  `sound dip(signal) { output signal * (1 - attack(0.005).decay(0.3)); }` it dips instead, and does not click
  if the next note comes after the dip. A silent note counts too: in
  `stack(note("[e3,b3]").s("strings"), s("hh*4").gain(0)).dip()`, the hi-hat is not heard and makes the
  chord dip four times. An echo of a note starts nothing. `.attack` and the like are for the notes, and do
  not change a shape of the effect, also if that is called `envelope`.
- **What changes does not click.** Levels go to a new value in 3 ms, and a time that jumps
  fades to its new place in 10 ms. `.duck` after an effect turns the whole down, also a `bd` in it.
- **An echo rings on after its section and after the score**, as after a note. A sound that never ends
  by itself, as one with `noise()`, stops with its section, or later, when nothing plays into it
  any more: a note, an echo, or a `.room` or `.delay` before it that still rings.

A sound with the name of a method, such as `gain`, comes before the method. Only the
methods about time, `.every`, `.jux`, `.off`, `.superimpose`, `.s` and `.param` keep their names: a
score that uses one of them cannot have a sound with a `signal` that is called so.

A sound with an input `pitch` cannot stand after a phrase, since the notes before it can have several.

## Parts of your own

A sound can use the sounds above it. An input `signal` is what stands before the
dot, as with the ready parts:

```text
sound wide_saw(pitch, apart = 0.004) {
  output 0.5 * (saw(pitch) + saw(pitch * (1 + apart)));
}

sound soften(signal, amount = 0.5) {
  output signal.lpf(8000 - 7000 * amount);
}

sound reed(pitch, envelope = attack(0.04).release(0.25)) {
  output 0.4 * wide_saw(pitch, 0.006).soften(0.8) * envelope;
}
```

The values in the brackets are in the order of the inputs. A sound may take the
name of a ready part and replaces it below that line. `soften` can also stand
[after a phrase](#after-a-phrase).

## Limits

- A sound plays 12 notes at once. One more takes the voice of an older one.
- A text defines at most 33 sounds that a score can play, and a sound has at most
  41 inputs that the score can give a value.
- A score has at most 8192 characters, and its sounds count.
- The sounds of a text take at most 4096 steps to write out. Each number, name,
  call and calculation is one, again each time its sound is used. A few lines that
  use each other in doubles would otherwise take for ever to read.
- A time ago that a score can set is at most 2 seconds. There is no such limit after a phrase.
- All times ago of a text add up to at most 348 seconds, which take 64 MB. One in a sound
  that notes play counts 12 times, as each of 12 notes keeps its own past. One after a phrase
  counts twice, for two ears. A `.comb` counts as 0.05 seconds ago. A `.delay` before an effect counts 4 seconds, and a `.room` 0.6.
- At most 64 sounds stand after phrases, counted after the names of the score are written out.
- Values are nested less than 128 deep, counted in the same way.

## From MoonBit

```moonbit nocheck
let { score, sounds, .. } = @instrument.read(text, @presets.standard())
let input = @mini.PlaybackInput::text(score, catalog=sounds.catalog())
let audio = @render.audio(input, sounds~)
```

A text that is edited is one `Draft`. Its places and edits are those of the whole text.
`@text` is the package `instrument/text`:

```moonbit nocheck
let draft = @mini.Draft(text, heading=@text.heading(@presets.standard()))
```

`read` replaces the sounds with spaces, so a mistake in the score is reported where
it is in the text. Why it is built this way is in
[ADR-0053](decisions/0053-instruments-are-written-above-the-score.md) and
[ADR-0056](decisions/0056-sounds-are-written-as-mini-is.md).
