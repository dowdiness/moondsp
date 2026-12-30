# Sounds after a phrase

- **Status:** Design. Reviewed twice and changed. All five steps are built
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
   `.late`, `.rev`, `.ply`, `.iter`, `.loopCycle`, `.scramble` and `.loopAt`, which also is about notes. They move notes and the steps of patterns in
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
  old place to the new in 10 ms. Neither clicks. Which of the two it is depends only on how far it goes
  from one reading of the score to the next: more than about 5 ms is a jump. So the steps of a pattern
  jump unless they are tiny, and signals move unless they are very fast.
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

**What sets a time is a line, not a staircase.** The score is read every 128 samples. An input of an effect
goes in a straight line from the last value read to the present one during the next 128 samples, as a step in a level
would click. In a note this is so for inputs that reach a time of `ago`. Other inputs of notes stay as they are today.
Two things take a value at once: a setting such as `q`, which a filter reads once for a block, and an input that would move a time farther
than an `ago` follows. That is a jump, and the `ago` fades to it. If nobody can calculate how far an input moves a time, as in `ago(a * b)`,
it goes in a line.

**A loop that can grow is turned down.** When a graph is compiled, it is calculated from its nodes by how much a loop can be louder after a turn: a number
counts as itself, a wave as 1, a sum as the sum, a filter as its peak. Where a cutoff or a time in the loop moves, a filter counts as without limit: it keeps
more than it gives, and lets that out when its cutoff falls. A loop of 0.9 with a wave in it and a cutoff that jumped grew without end. Without limit counts also what nobody knows,
such as an input that a score sets. A loop below 1 gets weaker by itself. It is never turned down, however
loud it is, so that an echo of 0.6 is one of 0.6 also for a chord.

The others are kept at 2.0, which is full scale at the usual master gain. The line knows the loudest sample
that it was given in the present window and in the one before. A window is one turn, and at least 10 ms. Above 2.0,
what is written is divided by the louder of the two, times 2.0. Turning down gets stronger at once and weaker by at most 3 dB a second.
Clipping makes the wave square, and so does a level that falls between two loud moments. With two windows of a turn, 1.2 times a struck note
and 1.2 times a single period both keep the ratio of peak to RMS that they had, over 50 seconds. Windows much
longer than a turn do harm as well: what was once too loud is then turned down at every turn until nothing is left. A loop of 5 ms with
windows of a second fell by 60 dB whenever a note was added. Only what is remembered is held to 2.0. What is heard is that and the input.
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
  sample. The balance and the ducking come from the code of voices, so that both use it. The filters
  are wired behind the effect as they are behind the sound of a note, but only those that the score sets. A high-pass that is wide open
  still turns the phase of low notes;
- where it plays into: another place, or the mix with its room and delay.

**Notes.** Voices stay in the pools that they have today, and all places share them. A voice knows the place that it plays into and
adds itself there and not to the mix, and keeps that place until it is silent or stolen. Samples that are not finite are
taken out of the input of a place before its graph reads it. A voice that plays into no
place takes today's path, and a text without places must give the same samples as today, bit for bit.

An instrument whose voices ring in one shared body cannot be divided among places, since the body is
behind the voices and plays into the mix. Before an effect the score is refused. No sound that an author can write has such a body;
hosts can make one.

**Order.** In each slice: voices, then places from the inside out, then the mix. The order is
computed when a score is installed.

**Room and delay before a place.** (Built. An effect that goes on through a change of the text keeps its room and delay, and gets one that is new.) `.room(0.5).crunch(2)` bends the room, so the room must
be in the input. A place whose phrase has `.room` or `.delay` before it gets a reverb or a delay of its own, with the settings of
the shared one, which runs into its input. Those settings and the tempo belong to the player today, and the scheduler has to be told
them. For an effect that only adds and scales nobody hears the order,
but it is what the text says, and it costs only where it is written (about 16 µs a block in a trial).

**Sleep.** A place sleeps when its input, its output and its lines are silent. It is reset then, and wakes with the first
input. While asleep it costs a comparison. An effect with a wave or noise of its own does not sleep, since it would go on
from another moment. It starts and stops with its section, on a grid of 128 samples, and fades in 5 ms.

### How the score speaks to a place

Values in brackets and methods about sound after a place change at times that the score decides.

> A place follows its values as a sounding note follows a signal.

A compiled score already knows for each note the way that leads from it outward to the whole score: every control, every
change of time and every branch that it stands in. A follower reads a control along that way at any
moment, with steps, rests, `.every` and signals. A place stands on the way of each note that goes through it, and
is marked there. What lies beyond the mark is the way of the place.

- **Where a note plays into** is the first mark on its way. That is not one more `Control`, which every reader
  of controls would have to know. Several of the trials did that, and their authors advise against it.
- **Where reading stops.** Rules 3 and 4 follow from the marks. A control about sound is read up to the next mark, one about notes to the
  end. This holds for notes and places alike: `x.gain(0.5).echo(0.3).gain(0.5)` gives a note 0.5 and the whole 0.5, not
  0.25 to the note.
- **A place's values in brackets** belong to its mark and are read there only, on the clock of the mark. In
  `x.echo(0.3).echo(0.07)` nothing has to decide which 0.3 or 0.07 is meant.
- **`.jux` is a pan on the way.** Each side has a place of its own, so the side cannot be a pan that the note gets when it starts: for a note that goes into a place, it is
  written on the way as `.pan(-1)` and `.pan(1)`, beyond the mark or before it, where the `.jux` stands.
- **A place can have more than one way.** `.every`, `.off` and `.superimpose` build the changed branch from what stands before
  them, so two ways can lead from one place. In `x.echo(0.3).every(2, gain(0.2))` one has the gain and one does not,
  and in `x.echo("0.3 0.1").every(2, fast(2))` each has its own clock. The way that counts is the one whose branch plays. If
  none does, the place keeps its values. Where two play at once, as with `.off`, the original counts. It is written first.
- The reads of all ways are counted with those of the notes when a score is admitted.
- A place in a section is spoken to while the section plays.

**Values are read ahead.** They are read at the start of a score, and then every 128 samples on the grid that signals have today, but
for the moment 256 samples later. All that is not a setting goes there in a straight line of 128 samples. A step falls somewhere between two readings, so
one block of reading ahead would end the line up to a block late. With two, a step of a pattern is over when it falls due. A note that starts at a step has its exact gain from its first
sample, what still rings does not click, and nothing has to know whether a value comes from a pattern or a signal or both. What rings changes 3 to 5 ms
early, which nobody can tell. The first values hold at once, and so do those of a place that sleeps.

An earlier version let the gain jump at the start of a note and hid the step with an offset that faded in 5 ms. For `.gain("1 0.2")` after an
echo that offset had as much energy below 200 Hz as the note itself, and was another one for each note.

### The end

A place is **released** when the score no longer speaks to it, as its section is over or the song has ended, and
no note plays into it any more. The silent cycles of an `.every` do not release it.

- It rings on with its last values.
- From a second after that on, a loop is held below a level that starts at its own loudness and falls evenly: by 1 dB a second if the loop gets weaker by itself, by 10 dB
  a second if it can grow. A loop that falls faster is not touched at all, so an echo of 0.6, or of 0.9 at 0.5 s, keeps every sample of its
  tail. 0.99 at 0.3 s ends after 100 seconds and not after 6 minutes, and 1.2 fades out in 11.
- The level is compared with each sample at its own moment, not turn by turn. So nothing depends on how long a turn is, and there is no point at
  which a slightly longer tail is suddenly cut.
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
right. If one of the two texts has places, it asks for a restart, with an error that says so.

Keeping them is left out of step 3, because nobody could use it: no host that replaces a score reads sounds of a text. When one
does, it can go on if both texts have the same places, with the same effects, one in another in the same way, and the lines are long enough.

What must stay possible: an echo that rings on while its phrase, its values or its effect are
rewritten. For that, a line belongs to the place, which hands it to the graph; it
is not something inside the compiled effect. A host that plays live will have to hand over places, which a
stream of scores as numbers cannot carry.

### Shapes and pitch in an effect

A shape in an effect restarts at each note that goes through it, and its note is over when no note
that goes through it is held. Notes that start at the same moment, as in a chord, restart it once. So
`sound pump(signal) { output signal * attack(0.2); }` can be written.

It starts from 0 and not from where it is, or an `attack` alone would do nothing after the first note. A note is
as long as it is written. When its voice falls silent or is taken by another note depends on what else
plays, and does not end it. An effect with shapes stays awake while its section plays, as what goes on behind a
closed shape is heard when the next note opens it.

`pitch` in an effect is refused. A chord has several and there is no reason to prefer one.

### How long a past is

A line cannot grow on the audio thread, so its length is decided with the text.

- **After a phrase**, all values of an input are in the text: numbers, steps, the ends of a signal. The
  largest time follows by calculating with ranges. A time whose range has no end is refused.
- **In a note**, an input can be set by a score that is not known yet. A time that depends on one may be at
  most 2 seconds. An input that is itself such a time takes no more than that from a score, which refuses a larger value, as for
  the parts of a shape. A time that is calculated from inputs stays at 2 seconds where it would be longer. A time of
  numbers only may be as long as it is.

### Limits, and why

| Limit | Reason |
|---|---|
| 64 places in a text, counted after names are written out | every place can run all the time: 64 are about 0.5 ms of a block of 2.67 ms at the cost aimed for, or 1.7 ms if each hears a room and a delay before it, and names can double each other |
| 348 seconds for all lines of a text, which are 64 MB | a browser tab. A time after a phrase counts twice, for two ears, and one in a note 12 times, for its voices: 0.3 s after a phrase takes 0.12 MB, 2 s in a note 4.6 MB |

There is no other limit on a time after a phrase. A delay before an effect counts 4 seconds and a room 0.6.

## Cost to aim for

For a block of 128 samples at 48 kHz, native release on this machine, both ears:

| | Trials | Aim |
|---|---|---|
| one echo of 0.3 s | 6.5 to 100 µs | at most 8 µs |
| one asleep | 0.3 to 0.5 µs | at most 0.5 µs |
| a text without places | | no change that can be measured, and the same samples |

The trials that ran loops sample by sample took 24 µs and more, those with runs 6.5 to 7 µs.
[Measured](../performance/2026-12-28-the-past-of-a-sound.md) in this repository: 7.4 to 8.4 µs on native, and too little to measure while asleep.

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
- 0.6 in a loop with an input of 3.6: the exact sum, nothing turned down. Which loops count as able to grow: a list of each kind.
- A loop of 5 ms that grows, with a note in every second: it stays loud.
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
  the note has its exact gain. With and without a note, a tail at 5 kHz leaves
  less than −70 dB below 300 Hz. The same with `.fadeOut(8)` after it.
- `x.gain(0.5).echo(0.3).gain(0.5)`: a note is 0.25 times as loud.
- `.gain("1 ~")`, `.echo("0.3 ~")` with and without a value of its own, `.every(2, gain(0.2))`, `x.every(2, echo(0.3)).gain(0.5)`, a value of 3 steps against one of 4, `.fadeOut(4)`,
  and each method about time on a pattern of values against the same on `.gain` of notes.
- 64 places with four numbers each: admitted, with as many notes as without them. With patterns in all of them the reads are counted, and
  a score that has too many is refused with what costs most.
- Blocks of a host of 1, 64, 100 and 128 samples: the same samples.
- Sleep: a place that wakes and one that never slept differ by less than 2e-5. An effect with a wave of its own does not sleep.
- A voice that is stolen while it plays into a place, and an instrument that plays into two.
- No place in the text: every existing render is equal bit for bit.

**The end**

- 1.2 at 0.3 s, at 5 ms and at 1.9 s, and 1 at 0.3 s: silent within 16 s, falling evenly. 0.99 at 0.3 s falls by 1 dB a second. Echoes of 0.6 at 0.3 s and 0.9 at
  0.5 s keep the samples they have without a release, also if the gate was shorter than the note.
- A note of 8 cycles that is held when its section ends: its echoes keep their level while it sounds.
- Noise in an effect stops with its section and comes back with it.
- A render that ends on `.echo(3)`. Playing again after the end starts with empty places.
- The audio thread allocates and frees nothing.

## Order of building

Each step is complete by itself, with its documentation. What is not there yet is refused with its reason, never
played in another way.

1. `ago` and `self` in the graph and in sounds that notes play: runs, jumps, turning down, silence, end.
2. Places with numbers in their brackets, and no method about sound after them: which place is which, voices that play into them, order,
   sleep, the end, and the command line. **The first goal sounds.**
3. Values that change, and methods about sound after a place.
4. Room and delay before a place.
5. Shapes restart with the notes.

Not in this order, as it waits for a host that needs it: `Cue::replace` with the same places.

## What it touches

- **Graph:** the node, runs, when a graph is silent, and the end of loops. The public builder of patches gets `ago`.
- **Sounds:** a sound whose `signal` is missing is dropped by the reader today, with only its name kept for a message. It has to be compiled
  as an effect, and the catalog has to say so, as it says what the envelope of a sound can do. How long its lines are depends on the values
  in the brackets, so it is compiled once for each place, after the score was read and before anything plays. The bank of sounds keeps what compiles
  it. The catalog has only its name and its inputs, so Mini needs to know nothing about graphs.
- **Mini:** an effect as a method, the table of places, the limits.
- **Score program:** the place on the way of a note, the way of a place, and the reads that are counted.
- **Voices and scheduler:** a destination for each voice, the strip shared with places, the order in a slice, reset.
- **Command line:** when a render ends.

Kept free, not built:

- A phrase as a value in brackets, `pad.under(kick)`: an input of an effect can later be the output of
  another place or phrase. The input of a place is therefore a list of lanes, not two special fields.
- A time in beats: a place reads its values with the clock of the score, so a value can later be written in beats.
- `1 / pitch`, which a string needs. Since then this can be written, as `1 / max(pitch, 20)` ([ADR-0063](../decisions/0063-a-divisor-stays-away-from-0.md)).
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
- **One way for each place.** The second version of this design. Read on the way of the changed branch, the 0.3 of `x.echo(0.3).every(2, gain(0.2))` is missing in every
  other cycle. Read on the other, the gain is never seen.
- **Events for values**, one for each step. This was the first version of this design. Every value of every place would take one of the
  256 events of each block, 64 places with four values all of them, and a place without values would not be there at all.

## What would show that this is wrong

- Authors expect `.gain` after an effect to be about notes, or cannot find where the whole begins.
- The reads of places make a score too costly that played before.
- Runs give other samples than single steps anywhere.
- An echo costs more than 16 µs on native, or eight of them drop out in a browser.
