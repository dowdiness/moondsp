# Sounds after a phrase

- **Status:** Design, before implementation. Reviewed once and changed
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
   input with a value of its own can be left out from the end, and has that value while a pattern
   rests. For an input without one, a value that is missing, or a rest in its pattern, is an error, and so
   is one value too many.
3. **A method about notes reaches the notes, wherever it stands.** These are `.s`, `.transpose`,
   `.attack`, `.hold`, `.decay`, `.sustain`, `.release`, `.gate`, `.speed`, `.begin`, `.end`, `.loopAt`,
   `.slice`, `.degradeBy`, and the inputs of the sound that the notes play, also as `.param`.
   `x.echo(0.3).transpose(3)` is `x.transpose(3).echo(0.3)`.
4. **A method about sound acts on what stands before it.** These are `.gain`, `.fadeIn`, `.fadeOut`,
   `.pan`, `.lpf`, `.hpf`, `.room`, `.delay` and `.duck`. They belong to each note before the first effect, and
   to the whole after it, tail included. `.gain("1 0.2").echo(0.3)` makes the second note quiet.
   `.echo(0.3).gain("1 0.2")` makes everything quiet while the second step lasts, the echo of the first
   note too. After an effect, `.duck` turns the whole down, also a `bd` that is part of it. To
   keep the drum, write `stack(s("bd*4"), bass.echo(0.3).duck(0.8))`.
5. **A method about time moves patterns, never seconds.** These are `.fast`, `.slow`, `.early`,
   `.late`, `.rev`, `.ply`, `.iter`, `.loopCycle` and `.scramble`. They move notes and the steps of patterns in
   brackets, and do to a pattern of values what they do to one of `.gain`.
   `x.echo(0.3).fast(2)` plays twice as many notes, and the echo stays at 0.3 seconds.
6. **Effects are heard in the order in which they are written.** `.echo(0.3).crunch(2)`
   bends the echo, `.crunch(2).echo(0.3)` echoes what is bent.
7. **A name that a text defines comes before the method of Mini with that name**, as for
   the inputs of a sound (ADR-0056, point 3). If the sound of a phrase has an input with the
   name of an effect, both are meant, and the text is refused. An effect cannot have the name of a method about
   time or of `.every`, `.jux`, `.off` and `.superimpose`, since these change what a whole line means.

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
| `x.echo(0.3).jux(rev())` | two, one for each side, as the sides are panned apart |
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

`.every` never needs a second place, as only one of its branches plays at a time. What a branch does
not say is absent while it plays: `.echo(0.3).every(2, gain(0.2))` has gain 1 in the other cycles. If the place
itself stands in the branch that is silent, nobody speaks to it, and it keeps the values it had:
in `x.every(2, echo(0.3)).gain(0.5)` the tail stays at 0.5.

`x.echo(0.3).every(2, crunch(2))` would send a place to another one in some cycles only. It is refused,
with that reason. Every place plays into one thing.

After `stack(a.echo(0.3), b)`, `.gain("1 0.2")` acts on the whole of `a.echo(0.3)` and on each
note of `b`. That follows from rule 4 for each member, and is heard only as the end of a note
that rings into the next step.

### Time in `ago`

- The time is exact: 0.3 seconds at 48 kHz is 14,400 samples. A time that falls between
  samples is read between them.
- A time that **moves** bends the pitch as a tape does. One that **jumps** fades from the
  old place to the new in 10 ms. Neither clicks. Signals move, steps of a pattern jump.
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
sample at a time. A loop closed by `ago` alone runs in pieces instead. Sample `k` of a run, counted from 0,
may read only what was written before the run, so every place that it reads must be at least `k + 1` samples back,
rounded down. The place that a fade leaves counts too. A run ends before the first sample of which that is not so, and at the
end of the slice that is being rendered.

This can be decided before the run if the time does not depend on the loop itself. A time that
does (`self.ago(0.01 + 0.001 * self.ago(0.2))`) runs one sample at a time, and so does a loop that
also holds an ordinary feedback edge. For an echo of 0.3 seconds a run is the whole block.
The result must not depend on where runs end. In the review, runs by this rule gave the same bits as single
steps in slices of 1 to 128 samples, with loops in loops, fades and times between samples.

**The place where it reads** is the time, in samples. Times are `Float` seconds, and 0.3 is then 14,400.0006
samples. A place that is as near to a whole sample as a `Float` can say is that sample. From
one sample to the next the place may move by up to 2 samples. Moving further is a jump:
the old place stays where it was and fades out linearly in 10 ms, the new one fades in. A jump during a fade waits
until the fade has ended, and then the latest time counts. So there are never more than two places to read.

**A signal that sets a time is a line, not a staircase.** The score is read every 128 samples. An input that
follows a signal goes in a straight line from the last value read to the present one during the next 128 samples. This is
so for all inputs of an effect, and in a note for those that reach a time of `ago`. Other inputs of notes stay as they are today.

**A loop that grows is turned down.** The line knows the loudest sample that it was given in the present
window and in the one before. A window is as long as the line, and at least one second. Above 2.0, which is full scale at the usual master
gain, what is written is divided by the louder of the two, times 2.0. Turning down gets stronger at once and weaker by at most 3 dB a second.
Clipping makes the wave square, and so does a level that falls between two loud moments, as in the first version of
this design. With two windows, 1.2 times a struck note and 1.2 times a single period both keep the ratio of peak to RMS that they had,
over 50 seconds. Only what is remembered is held to 2.0. What is heard is that and the input.
Samples that are not finite are written as 0 and do not count. Outside a loop nothing is turned down.

**The length of a line** is the longest time, one block more, as outside a loop the block is written before it is read, and one
sample for reading between samples.

**Whether a line is silent.** It counts for how many samples nothing above −100 dB has been
written. When that is its whole length, nothing audible can come out, whatever the time is.
A graph is silent when its output is, for a block today. That would end a voice between two echoes. So its
lines have to be silent as well, or its output for as long as all its lines together: in
`saw(pitch).ago(0.01) * decay(0.4)` the wave goes on in the line for ever.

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
adds itself there and not to the mix, and keeps that place until it is silent or stolen. So a pool no longer has one output: each voice is
checked for samples that are not finite before it is added. A voice that plays into no
place takes today's path, and a text without places must give the same samples as today, bit for bit.

An instrument whose voices ring in one shared body cannot be divided among places. If it
plays both into a place and elsewhere, the score is refused. No sound that an author can write has such a body;
hosts can make one.

**Order.** In each slice: voices, then places from the inside out, then the mix. The order is
computed when a score is installed.

**Room and delay before a place.** `.room(0.5).crunch(2)` bends the room, so the room must
be in the input. A place whose phrase has `.room` or `.delay` before it gets a reverb or a delay of its own, with the settings of
the shared one, which runs into its input. Those settings and the tempo belong to the player today, and the scheduler has to be told
them. For an effect that only adds and scales nobody hears the order,
but it is what the text says, and it costs only where it is written (about 16 µs a block in a trial).

**Sleep.** A place sleeps when its input, its output and its lines are silent. It is reset then, and wakes with the first
input. While asleep it costs a comparison. An effect with a wave or noise of its own does not sleep, since it would go on
from another moment.

### How the score speaks to a place

Values in brackets and methods about sound after a place change at times that the score decides.

> A place follows its values as a sounding note follows a signal.

A compiled score already knows for each note the way that leads from it outward to the whole score: every control, every
change of time and every branch that it stands in. A follower reads a control along that way at any
moment, with steps, rests, `.every` and signals. A place gets such a way of its own, which starts at the place. Its values are what
that way says now. There are no events for them, so they need no part of the 256 events of a block.

Rules 3 and 4 then follow from the way of a note: it passes the places that the note goes through. Reading
a control about sound stops at the first place, reading one about notes goes on to the end.

- The first place on the way of a note is where the note plays into. That is a field of the row, as the pan of
  `.jux` is, and not one more `Control`, which every reader of controls would have to know. Several of the
  trials did that, and their authors advise against it.
- When copied notes share a place, its values are read on the way of the original.
- Values are read at the start of a score, every 128 samples on the grid that signals have today, and again
  when a note starts that goes through the place, so that the note finds the values written for it. A step of a pattern without a note is
  heard up to 2.7 ms late, which nobody can tell.
- What these reads cost is counted with those of the notes when a score is admitted.
- A place in a section is spoken to while the section plays.

**A gain that changes does not click and does not soften an attack.** This holds for each lane with
a gain: both ears of the mix, the room and the delay.

- Between two reads on the grid, a gain goes in a straight line. That hides the steps of signals and of patterns.
- When a note starts at a step of a pattern, the gain jumps, and the note has its exact gain from its first
  sample. The jump would make a step in what still rings. Its height is known from the last sample, and it is
  added to the output and fades to 0 in 5 ms. This leaves a soft low bump, under the attack of a
  note only. Signals keep to their line there and do not jump.

An input of an effect that jumps with a note is a step in its calculation, as in a note today. Only the
time of an `ago` does more.

### The end

A place is **released** when the score no longer speaks to it: its section is over, or the song has ended.
The silent cycles of an `.every` do not release it.

- It rings on with its last values.
- A loop that would not end by itself is closed. That is one whose loudest sample falls by less than 1 dB a second from one window
  after the release to the next. From then on, what is written is multiplied by a number that halves each second. As that counts
  again at every turn, 1.2 at 0.3 s is silent 6 seconds after the music, and 1.2 at 2 s after 11. An echo of 0.6, or of 0.9 at 0.5 s, falls
  faster than that and keeps its whole tail.
- An effect that sounds without any input, such as one that adds noise, would never end. As a note without an
  end stops with its note, it stops with its section, in 5 ms. Whether an effect is one can be seen in its text, by
  the same analysis that notes have; `self.ago` counts as something that comes to an end.
- When the section comes again, the release is over, and what is left of the past is still there.

`self.ago` in a note is released by the end of the note, with the same rules. The voice is in use until then.

A render ends today 2 seconds after the last voice or audible sample. It has to ask places as well: an echo of 3 seconds would be cut.
Starting again, stopping and a fault of the transport reset places, as they do voices and the shared room.

### Changing the text

Nobody can change a playing score with sounds of its own today: the browser does not read them, and the command line
renders one text. So keeping an echo through a change is not built here. `Cue::replace` in the library still has to do something
right. If both texts have the same places, with the same effects, one in another in the same way, and the lines are long enough, it goes on and the
places take the new values. Otherwise it asks for a restart, with the error that it has for a changed arrangement.

What must stay possible: an echo that rings on while its phrase, its values or its effect are
rewritten. For that, a line belongs to the place, which hands it to the graph; it
is not something inside the compiled effect. A host that plays live will have to hand over places, which a
stream of scores as numbers cannot carry.

### Shapes and pitch in an effect

A shape in an effect restarts at each note that goes through it, and its note is over when no note
that goes through it is held. Notes that start at the same moment, as in a chord, restart it once. So
`sound pump(signal) { output signal * attack(0.2); }` can be written. This comes after the first goal; until then
such a sound is refused after a phrase, with that reason.

`pitch` in an effect is refused. A chord has several and there is no reason to prefer one.

### How long a past is

A line cannot grow on the audio thread, so its length is decided with the text.

- **After a phrase**, all values of an input are in the text: numbers, steps, the ends of a signal. The
  largest time follows by calculating with ranges. A time whose range has no end is refused.
- **In a note**, an input can be set by a score that is not known yet. A time that depends on one may be at
  most 2 seconds. An input that is itself such a time takes no more than that from a score, which refuses a larger value, as for
  the parts of a shape. A time that is calculated from inputs stays at 2 seconds where it would be longer. A time of
  numbers only may be as long as it is. All times ago in one sound together are at most 29 seconds, which are 64 MB with 12 voices.

### Limits, and why

| Limit | Reason |
|---|---|
| 64 places in a text, counted after names are written out | every place can run all the time: 64 are about 0.5 ms of a block of 2.67 ms at the cost aimed for, and names can double each other |
| 64 MB for all lines of a text, voices counted | a browser tab. 0.3 s after a phrase takes 0.12 MB, 2 s in a note of 12 voices 4.6 MB |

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

- An impulse of 1 through `signal + 0.5 * self.ago(0.01)` at 1 kHz: exactly 1, 0.5, 0.25 at samples 0, 10, 20, and 0 elsewhere.
- Every hundredth of a second up to 2 s at 48 and 44.1 kHz where it is a whole sample: an impulse comes back as one sample. 0.07 s is one that a `Double` misses.
- The same with slices of 1, 3, 7, 10, 11 and 128 samples: equal bit for bit. Also with loops of 10 and 7
  samples, one inside the other's sound, with a time that moves, and with a fade.
- A time of 10.5: 0.25 and 0.25 at samples 10 and 11.
- Time 0 and below in a loop: one sample. Time 0 outside: the input. Outside a loop, the longest time of a line with blocks of 128.
- A ramp as input. A time that goes from 100 to 110 samples in 128: a straight line. A jump from
  100 to 1000: at half of the fade, the mean of both places. Two jumps 3 ms apart: the second waits.
- A time that becomes shorter than the run, within one block, reads nothing unwritten: compared with a
  reference that computes sample by sample. A time that is computed in the sound, `0.005 + 0.004 * sine(0.5)`.
- 1.2 in a loop for 50 s: never above 2.0 in the line. For a note struck once (0.3 s) and for a single period (time of one period), the ratio
  of peak to RMS at 48 s is that at 6 s to within 5%. One sample that is not finite does not silence it.
- Reset: nothing of the past is heard, and the cost does not depend on the length.
- A voice with `self.ago(0.5)` is still in use 0.4 s after a click, and free after its loop is silent. A stolen one starts empty.

**A place**

- Text of the first goal: the notes, and 0.3 s later 0.6 of them through the filter, compared with a model
  that is written apart. Three notes overlapping in one echo equal the sum of three texts.
- Each row of the table of places above: number of places, and which notes play into which.
- Each of rules 3 to 6 as a pair of texts that must be equal, and a pair that must differ.
- `.echo()` with all values its own.
- `.gain("1 0.2")` before and after an echo, with levels by hand. With a note at the step, the first sample of
  the note has its exact gain, and what rings makes no larger step from sample to sample than it does by itself. Without one, a tail at 5 kHz leaves
  less than −70 dB below 300 Hz.
- `.gain("1 ~")`, `.echo("0.3 ~")` with and without a value of its own, `.every(2, gain(0.2))`, `x.every(2, echo(0.3)).gain(0.5)`, a value of 3 steps against one of 4, `.fadeOut(4)`,
  and each method about time on a pattern of values against the same on `.gain` of notes.
- 64 places with four values each: admitted, with as many notes as without them.
- Blocks of a host of 1, 64, 100 and 128 samples: the same samples.
- Sleep: a place that wakes and one that never slept differ by less than 2e-5. An effect with a wave of its own does not sleep.
- A voice that is stolen while it plays into a place, and an instrument that plays into two.
- No place in the text: every existing render is equal bit for bit.

**The end**

- The growing loop is silent within 10 s after the music ends. Echoes of 0.6 at 0.3 s and 0.9 at 0.5 s keep the samples they have without a
  release. Noise in an effect stops with its section and comes back with it.
- A render that ends on `.echo(3)`. Playing again after the end starts with empty places.
- The audio thread allocates and frees nothing.

## Order of building

Each step is complete by itself, with its documentation. What is not there yet is refused with its reason, never
played in another way.

1. `ago` and `self` in the graph and in sounds that notes play: runs, jumps, turning down, silence, end.
2. Places with numbers in their brackets, and no method about sound after them: which place is which, voices that play into them, order,
   sleep, the end, `check` and `render`. **The first goal sounds.**
3. Values that change, and methods about sound after a place. `Cue::replace` with the same places.
4. Room and delay before a place.
5. Shapes restart with the notes.

## What it touches

- **Graph:** the node, runs, when a graph is silent, and the end of loops. The public builder of patches gets `ago`.
- **Sounds:** a sound whose `signal` is missing is dropped by the reader today, with only its name kept for a message. It has to be compiled
  as an effect, and the catalog has to say so, as it says what the envelope of a sound can do.
- **Mini:** an effect as a method, the table of places, the limits.
- **Score program:** the place on the way of a note, the way of a place, and the reads that are counted.
- **Voices and scheduler:** a destination for each voice, the strip shared with places, the order in a slice, reset.
- **Command line:** when a render ends.

Kept free, not built:

- A phrase as a value in brackets, `pad.under(kick)`: an input of an effect can later be the output of
  another place or phrase. The input of a place is therefore a list of lanes, not two special fields.
- A time in beats: a place reads its values with the clock of the score, so a value can later be written in beats.
- `1 / pitch`, which a string needs. Dividing by what moves stays refused; a string will be a ready part.
- The browser editor, which does not read sounds of a text yet, and an echo that rings on through a change.
- A place that plays into another in some cycles only.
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
- **Events for values**, one for each step. This was the first version of this design. Every value of every place would take one of the
  256 events of each block, 64 places with four values all of them, and a place without values would not be there at all.

## What would show that this is wrong

- Authors expect `.gain` after an effect to be about notes, or cannot find where the whole begins.
- The reads of places make a score too costly that played before.
- Runs give other samples than single steps anywhere.
- An echo costs more than 16 µs on native, or eight of them drop out in a browser.
