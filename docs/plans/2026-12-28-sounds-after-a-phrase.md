# Sounds after a phrase

- **Status:** Design, before implementation
- **Date:** 2026-12-28
- **Builds on:** [ADR-0056](../decisions/0056-sounds-are-written-as-mini-is.md),
  [Sound notation](../sound-notation.md)
- **Issue:** [#651](https://github.com/dowdiness/moondsp/issues/651)

## The problem

Mini writes notes, and a `sound` says how a note sounds. Two things cannot be written:

1. A sound that hears its own past. There is no echo, no string, no flanger.
2. A sound put after a phrase. `sound soften(signal, amount)` works in other sounds
   only. All notes of a phrase cannot go through one thing together.

So the only echo is the built-in `.delay`, which an author can neither read nor change.

The first goal is that this text sounds, and that its last echo rings out:

```text
sound drop(pitch, envelope = decay(0.15)) {
  output sine(pitch) * envelope;
}

sound echo(signal, time) {
  output signal + 0.6 * self.ago(time).lpf(1500);
}

note("e4 ~ b4 g4 ~ ~ ~ ~").s("drop").echo(0.3)
```

It is judged by three things: it can be written, it is natural to write, and others can
read it. Nothing here is for playing by hand.

## What a text means

### Words

- An **effect** is a `sound` with an input `signal` whose other inputs have a value or
  are given one.
- A **place** is one effect written once after a phrase, together with its past.
- `x.ago(t)` is `x` as it was `t` seconds ago. `self` is what the sound it is written in
  gives. `self` is written only as `self.ago(t)`, because the present of a sound cannot
  depend on itself.

### Rules

1. **One written place is one effect.** All notes of the phrase, chords too, go through it
   together. It is not one for each note.
2. **Its values are in the brackets**, in the order of the inputs, without `signal` and
   `envelope`. Each takes what `.gain(...)` takes: a number, a pattern or a signal. An
   input with a value of its own can be left out from the end. One without a value that is
   not given is an error, and so is one too many.
3. **A method about notes reaches the notes, wherever it stands.** `.s`, `.transpose`,
   `.attack` to `.release`, `.gate`, `.speed`, `.slice`, `.degrade` and the inputs of
   the sound that the notes play. `x.echo(0.3).transpose(3)` is `x.transpose(3).echo(0.3)`.
4. **A method about sound acts on what stands before it.** `.gain`, `.pan`, `.lpf`,
   `.hpf`, `.room`, `.delay` and `.duck` (with the methods that set the resonance) belong to
   each note before the first effect, and to the whole after it, tail included.
   `.gain("1 0.2").echo(0.3)` makes the second note quiet. `.echo(0.3).gain("1 0.2")` makes
   everything quiet while the second step lasts, the echo of the first note too.
5. **A method about time moves patterns, never seconds.** `.fast`, `.slow`, `.early`,
   `.late`, `.rev`, `.ply` and the like move notes and the steps of patterns in brackets.
   `x.echo(0.3).fast(2)` plays twice as many notes, and the echo stays at 0.3 seconds.
6. **Effects are heard in the order in which they are written.** `.echo(0.3).crunch(2)`
   bends the echo, `.crunch(2).echo(0.3)` echoes what is bent.
7. **A name that a text defines comes before the method of Mini with that name**, as for
   the inputs of a sound (ADR-0056, point 3). If the sound of a phrase has an input with the
   name of an effect, both are meant, and the text is refused.

Rule 4 is the one that has to be learnt. Nothing in the text marks where notes end and the
whole begins except the first effect itself. The documentation says it with the two examples
above.

### Which written place is which

| Written | Places |
|---|---|
| `stack(a, b).echo(0.3)` | one, which hears both |
| `stack(a.echo(0.3), b.echo(0.3))` | two |
| `let p = x.echo(0.3); stack(p, p)` | two: each use of a name is written out |
| `x.echo(0.3).echo(0.07)` | two, the first heard by the second |
| `x.every(2, echo(0.3))` | one. It gets the notes of every other cycle and rings on through the others |
| `x.echo(0.3).every(2, transpose(7))` | one for both branches |
| `x.echo(0.3).jux(rev())` | two, one for each side |
| `x.echo(0.3).superimpose(transpose(7))`, also `.off` | one. The copied notes go into it too |
| `x.echo(0.3).superimpose(gain(0.2))`, also `.off` | two, see below |
| two sections of a song | their own |
| one section played twice | the same one |

`.superimpose` and `.off` copy what stands before them and change the copy. If the change
consists of methods about notes and time only, the copy is more notes, and by rule 3 they go to
the place that is there. If it has a method about sound or an effect, the copy is another sound as a
whole, which one place cannot give, so the copy has a place of its own. Where the copy feeds
the first place, that place takes its values from the original, not from the copy: with `.off`
the two would otherwise contradict each other.

`.every` never needs a second place for its branches, as only one of them plays at a
time. A method about sound in one branch holds in the cycles of that branch and is absent in
the others.

After `stack(a.echo(0.3), b)`, `.gain("1 0.2")` acts on the whole of `a.echo(0.3)` and on each
note of `b`. That follows from rule 4 for each member, and is heard only as the end of a note
that rings into the next step.

### Time in `ago`

- The time is exact: 0.3 seconds at 48 kHz is 14,400 samples. A time that falls between
  samples is read between them.
- A time that **moves slowly** bends the pitch as a tape does. One that **jumps** fades from the
  old place to the new in 10 ms. Neither clicks.
- Before the sound began there is silence.
- In a loop the shortest time is one sample. Shorter times, also below 0, count as that.
- The longest time follows from the text (see "How long a past is").

## How it runs

### One graph node: `ago`

`ago` is a node of the compiled graph like a filter, not a second engine. It has a line, a
place where it reads, and the input that is written to the line.

**Reading and writing are apart.** Within one run of samples, the node first reads, and its
input is written after all nodes of the run have been computed. An edge into an `ago` can therefore close
a loop, without the one-sample tap that other feedback edges need, and the time stays exact.
Outside a loop the input is known before, so it is written first, and time 0 is the input
itself.

**Loops run in runs.** Today everything between the two ends of a feedback edge runs one
sample at a time. A loop closed by `ago` alone runs in pieces instead. The length of a run is
the largest for which no sample that it reads is one that it has still to write:

- it ends at the end of the slice that is being rendered;
- it ends before the first sample at which any `ago` of the loop reads nearer than the samples since the
  run began. The place where a glide is now, and the place that a fade leaves, count too, and reading
  between samples needs one more;
- it is at least one sample.

This can be decided before the run if the time does not depend on the loop itself. A time that
does (`self.ago(0.01 + 0.001 * self.ago(0.2))`) runs one sample at a time, and so does a loop that
also holds an ordinary feedback edge. For an echo of 0.3 seconds a run is the whole block.
The result must not depend on where runs end: that is a test, not a hope.

**The place where it reads.** The first time after a reset is taken at once. When the time
then changes by at most half a sample for each sample of 128 (64 samples), the place goes to the new time in a straight
line over 128 samples, starting again at each change. That takes the steps out of a signal, which
the score samples every 128 samples. A larger change fades over 10 ms, linearly, from the old place to
the new. A change that comes during a fade waits until the fade has ended, and then the
latest time counts. So there are never more than two places to read.

**A loop that grows is turned down.** The line keeps the loudest level that it was given,
which falls by half in about 3 seconds. Above 2.0, which is full scale at the usual master
gain, what is written is divided by it, times 2.0. Turning down keeps the wave as it is; clipping
makes it square within a minute. Only what is remembered is turned down, not what is heard now.
Outside a loop nothing is turned down.

**Whether a line is silent.** It counts for how many samples nothing above −100 dB has been
written. When that is its whole length, nothing audible can come out, whatever the time is.
What is below 1e-20 is written as 0. A graph is silent when its output is and all its lines are. Today one quiet block
is enough, which would end a voice between two echoes.

**Reset** takes constant time: a line knows how much has been written since, and what is
older reads as 0.

### A place

A place has:

- one running graph for each ear, from the same compiled effect. The nodes of the graph
  are not all stereo, and a second graph is simpler than making them so. The cost below includes both;
- an input for each ear, where notes and inner places add what they give;
- a strip: gain, pan, the two filters, room, delay and duck, meaning what they mean for a stereo
  sample. The gains and the balance come from the code of voices, taken out so that both use it. The filters
  are wired behind the effect as they are behind the sound of a note;
- where it plays into: another place, or the mix with its room and delay.

**Notes.** Voices stay in the pools that they have today, and all places share them. A voice knows the place that it plays into and
adds itself there and not to the mix. It keeps that place until it is silent. A voice that plays into no
place takes today's path, and a text without places must give the same samples as today, bit for bit.

An instrument whose voices ring in one shared body cannot be divided among places. If it
plays both into a place and elsewhere, the score is refused. No sound that an author can write has such a body;
hosts can make one.

**Order.** In each slice: voices, then places from the inside out, then the mix. The order is
computed when a score is installed.

**Room and delay before a place.** `.room(0.5).crunch(2)` bends the room, so the room must
be in the input. A place whose phrase has `.room` or `.delay` before it gets a reverb or a delay of its own, with the settings of
the shared one, which runs into its input. For an effect that only adds and scales nobody hears that,
but it is what the text says, and it costs only where it is written (about 16 µs a block in a trial).

**Sleep.** A place sleeps when its input, its output and its lines are silent. It wakes with the first
input. While asleep it costs a comparison.

### How the score speaks to a place

Values in brackets and methods about sound after a place change at times that the score
decides. They are neither notes nor controls of notes. The score gets one new kind of event for them:

> A **setting** says that from here on, and as long as it lasts, one written value of one place is this
> (a number, or a signal to be followed).

- Each value that is written has its own settings: one for each step of its pattern, or one for each
  cycle if it is a number or a signal. Settings begin exactly where steps do. Two values in one place never
  have to share a grid.
- Values of the same kind are combined as they are on a note: `.gain(0.5).gain(0.5)` is
  0.25, a later `.lpf` replaces an earlier one. A rest in a pattern, and the other branch of an `.every`,
  is a setting that says "absent".
- At one moment settings come before notes, so that a note finds the values that are written for it.
- A text that starts or is changed in the middle of a step reads the settings that are already
  under way. No separate table of first values is needed.
- Timing methods act on settings as on notes. `.degrade`, `.slice` and what else is about notes
  do not.

A note carries its place as it carries its pan from `.jux`: a field of the row, beside the
controls. It is not one more `Control`, which every reader of controls would have to know. Several of the
trials did that, and their authors advise against it.

**A signal** is read every 128 samples, as for notes.

**A step of the strip does not click and does not soften an attack.** When a gain jumps, the
sample of the tail just before the jump is known, and so is the height of the step it would make. That step is
added to the output and fades to 0 in 5 ms. The first sample after the jump continues the last one, and a note that
starts there has its exact gain from its first sample. Nothing is added when nothing was sounding.
This holds for each lane that has a gain: both ears of the mix, the room and the delay.

An input of an effect that jumps is a step in its calculation, as in a note today. Only the
time of an `ago` does more.

### The end

A setting has an end, so a place knows whether the score still speaks to it. When no setting is under
way, the place is **released**: its section is over, the song has ended, or the text no longer has it.

- It rings on as it is. An echo of 0.6 is gone by itself.
- A loop that is being turned down, or that still sounds 10 seconds later, is closed: what it
  remembers falls by 6 dB each second. As that counts again at every turn, it is silent a few seconds later.
- An effect that sounds without any input, such as one that adds noise, would never end. As a note without an
  end stops with its note, it stops with its phrase, in 5 ms. Whether an effect is one can be seen in its text, by
  the same analysis that notes have; `self.ago` counts as something that comes to an end.
- A setting that comes again ends the release, and the past is still there.

`self.ago` in a note is released by the end of the note, with the same rules. The voice is in use until then.

The end of a render waits for places as it waits for voices.

### Changing the text

A changed text gives new places. Before it is installed each is compared with those that run:

1. Only a running place of the same effect, with lines long enough for the new text, can go on.
2. Among those, the same phrase before the dot as written counts most, then the same brackets, then the
   distance in the order of places. Each running place is taken once; the best pair is taken first.
3. What a place plays into may change. `x.echo(0.3)` changed to `x.echo(0.3).crunch(2)` keeps its echo.
4. A place that goes on keeps its graphs and its past, and takes the new values. Its strip steps without a click.
5. A new place starts empty, except for notes that already sound: they stay where they are.
6. A place that nobody takes is released. It keeps what it played into, if that goes on or rings as well, and otherwise
   plays into the mix. It is let go when it is silent and no voice plays into it.

Comparing, compiling and allocating happen where a score is prepared or replaced. The
audio thread allocates and frees nothing; places that have ended are dropped at the next replacement.

A changed definition of a `sound` still makes a new player, as today, and cuts everything. To let
an echo ring on while its effect is rewritten is wanted later. For that, a line belongs to the place, which hands it to the graph; it
is not something inside the compiled effect.

### Shapes and pitch in an effect

A shape in an effect restarts at each note that goes through it, and its note is over when no note
that goes through it is held. Notes that start at the same moment, as in a chord, restart it once. So
`sound pump(signal) { output signal * attack(0.2); }` can be written. This comes after the first goal; until then
such a sound is refused after a phrase, with that reason.

`pitch` in an effect is refused. A chord has several and there is no reason to prefer one.

### How long a past is

A line cannot grow on the audio thread, so its length is decided with the text.

- **After a phrase**, all values of an input are in the text: numbers, steps, the ends of a signal. The
  largest time follows by calculating with ranges. The line is that long, at least one second, so that
  changing 0.1 to 0.9 keeps the past. A time whose range has no end is refused.
- **In a note**, an input can be set by a score that is not known yet. A time that depends on one may be at
  most 2 seconds, and a larger value in the score is refused, as for the parts of a shape. A time of
  numbers only may be as long as it is.

### Limits, and why

| Limit | Reason |
|---|---|
| 64 places in a text, counted after names are written out | every place can run all the time: 64 are about 0.45 ms of a block of 2.67 ms at the cost aimed for, and names can double each other |
| 64 released places; one more fades out the oldest in 20 ms | the same, for someone who changes the text all the time |
| 64 MB for all lines of a text, voices counted | a browser tab. 0.3 s after a phrase takes 0.4 MB, 2 s in a note of 12 voices 4.6 MB |

There is no other limit on a time after a phrase.

## Cost to aim for

For a block of 128 samples at 48 kHz, native release on this machine, both ears:

| | Trials | Aim |
|---|---|---|
| one echo of 0.3 s | 6.5 to 100 µs | at most 8 µs |
| one asleep | 0.3 to 0.5 µs | at most 0.5 µs |
| a text without places | | no change that can be measured, and the same samples |

The trials that ran loops sample by sample took 24 µs and more, those with runs 6.5 to 7 µs.
The numbers are measured again in this repository and kept in `docs/performance/`.

## Tests

Expected values are worked out by hand. Rates are round where that makes counting easier.

**`ago`**

- An impulse of 1 through `signal + 0.5 * self.ago(10 samples)`: 1, 0.5, 0.25 at samples 0, 10, 20, and 0 elsewhere.
- The same with slices of 1, 3, 7, 10, 11 and 128 samples: equal bit for bit. Also with two loops of 10 and 7
  samples, one inside the other's sound, and with a time that moves.
- A time of 10.5: 0.25 and 0.25 at samples 10 and 11.
- Time 0 and below in a loop: one sample. Time 0 outside: the input.
- A ramp as input, time from 100 to 110 samples: a straight line for 128 samples, then exactly the new place. From
  100 to 1000: at half of the fade, the mean of both places.
- A time that becomes shorter than the run, within one block, reads nothing unwritten: compared with a
  reference that computes sample by sample.
- `1.2 * self.ago` for 50 s: never above 2.0 in the line, and the ratio of peak to RMS stays that of a sine to within 5%.
- Reset: nothing of the past is heard, and the cost does not depend on the length.
- A voice with `self.ago(0.5)` is still in use 0.4 s after a click, and free after its loop is silent.

**A place**

- Text of the first goal: the notes, and 0.3 s later 0.6 of them through the filter, compared with a model
  that is written apart. Three notes overlapping in one echo equal the sum of three texts.
- Each row of the table of places above: number of places, and which notes play into which.
- Each of rules 3 to 6 as a pair of texts that must be equal, and a pair that must differ.
- `.gain("1 0.2")` before and after an echo, with levels by hand. The first sample of the attack at the step has its exact gain. No
  second difference at the step above that of the sound itself.
- `.gain("1 ~")`, `.every(2, gain(0.2))` and a value of 3 steps against one of 4.
- A text that starts in the middle of a step.
- Sleep: a place that wakes gives the same samples as one that never slept.
- No place in the text: every existing render is equal bit for bit.

**The end and changes**

- The growing loop is silent within 10 s after the music ends, and an echo of 0.6 has the same tail as without a
  release. Noise in an effect stops with its section and comes back with it.
- For each: another note, another number, a line above, brackets and phrase at once, the effect gone, an effect
  added behind, the text put in again. Samples are equal up to the change, no click after it, and the tail goes where the rules
  say.
- Two hundred changes in a row: memory does not grow, and the audio thread allocates nothing.

## Order of building

Each step is complete by itself, with its documentation.

1. `ago` and `self` in the graph and in sounds that notes play: runs, turning down, silence, end.
2. Settings and places: the rules above, the strip, sleep, order, the end. **The first goal sounds.** `moondsp check`
   and `render` know places.
3. Places go on when the text changes.
4. Room and delay before a place.
5. Shapes restart with the notes.

Until step 4, `.room` or `.delay` before an effect is refused with its reason, not played in another
order. Until step 3, a changed text releases all places, and they ring out beside the new ones.

Kept free, not built:

- A phrase as a value in brackets, `pad.under(kick)`: an input of an effect can later be the output of
  another place or phrase. The input of a place is therefore a list of lanes, not two special fields.
- A time in beats: settings know the clock, so a value can later be written in beats.
- `1 / pitch`, which a string needs. Dividing by what moves stays refused; a string will be a ready part.
- The browser editor, which does not read sounds of a text yet.
- `--layers` measures notes before they enter a place, and says so.

## Alternatives

Eleven trials were built, by different authors from the same task, and 28 texts were rendered with each.

- **One echo for each note** (the effect as part of the instrument). Little to build. But notes that ring keep their voices,
  a fast phrase cuts itself, `crunch` cannot bend a sum, and it costs a loop for each note.
- **The whole text as one graph.** A phrase becomes a value like any other, which is the most that a language could say.
  It needed a second reader of scores and replaces everything at each change. The meaning of rules 3 and 4 is
  from there.
- **A recording that effects read, with an engine of its own.** The cheapest at 6.5 µs, and the source of the rule that the past belongs
  to the place. It is a second machine beside the graph, with its own filters and oscillators.
- **Echo as more notes in the score.** Cheap for simple echoes. A filter in the loop, `crunch` and moving times cannot be said that way.
- **Rendering ahead.** Nothing to do while playing, but no signal and no change can be heard at once.
- **Silent notes as carrier of values.** Works with what is there. It needs a second kind of pool whose notes do not sound, and steps fall on a grid of 240 in a cycle.
  Settings keep the idea and drop both.

## What would show that this is wrong

- Authors expect `.gain` after an effect to be about notes, or cannot find where the whole begins.
- Settings make the score slower for texts without places, or the event limit of a block is reached by ordinary texts.
- Runs give other samples than single steps anywhere.
- An echo costs more than 16 µs on native, or eight of them drop out in a browser.
