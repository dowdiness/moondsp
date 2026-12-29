# Sounds in the browser editor

- **Status:** Design. Nothing is built
- **Date:** 2026-12-29
- **Builds on:** [ADR-0056](../decisions/0056-sounds-are-written-as-mini-is.md),
  [Sounds after a phrase](2026-12-28-sounds-after-a-phrase.md)
- **Issue:** [#805](https://github.com/dowdiness/moondsp/issues/805)

## The problem

The command line plays a text with sounds and effects of its own. The browser editor refuses
the same text: it reads the score only. So the place where people write music by ear is the one
place where they cannot write a sound.

The first goal is that this text plays in the editor, and that `saw` can be changed to `square`,
or `0.3` to `0.2`, while it plays:

```text
sound beep(pitch, open = 2000) { output 0.4 * saw(pitch).lpf(open) * decay(0.4); }
sound echo(signal, time) { output signal + 0.6 * self.ago(time).lpf(1500); }

note("a4 ~ e5 a5").s("beep").open("500 4000").echo(0.3)
```

It is judged by writing: a text means the same as on the command line, a change is heard soon,
and a mistake says where it is and leaves the music alone.

## What a change means

**One law:** after a change, one hears the notes that had started, played to their end as the old
text says, and the notes that start from then on, as the new text says. Nothing else happens. The
beat goes on, nothing is cut, and nothing is faded in or out.

From it follow:

1. A sound that is changed is heard from its next note. A note that sounds keeps the old sound,
   and what its score says to it.
2. An effect that is not changed goes on with its past. The notes of the old text and of the new
   one go through it together.
3. An effect that is changed, moved or taken away hears no new notes. The old notes still go
   through it, and its echoes ring out as the old text says. A changed one starts beside it with an empty past.
   So `.echo(0.3)` that becomes `.echo(0.2)` does not bend the pitch of the echoes on the way.
4. An effect that hums stops when it is taken away, in the 5 ms that it always takes.
5. A text with a mistake changes nothing. The last good text goes on, and the mistake is
   shown at its place, in the sounds or in the score.
6. Sounds and score change together, at the same sample. No note is heard with the sounds of one text
   and the score of another.

What is shared by all is not in the law: `.duck`, the two sends and the master chain hear old and new
notes together, as they hear all notes. The settings of the delay and the master change at once, as today.

A song whose sections are arranged differently still asks for a restart, as today. This is about
the score and not about its sounds, so it is not changed here.

## Where it runs

```text
page          editor, marks, controls
   | wire of the text                            ^ mistakes, receipts, positions
compiler worker     reads the text, compiles the score, lists the effects
   | sounds + effects (message), score (shared memory, as today)
engine worker       one player. Prepares sounds between blocks, renders ahead
   | ring of samples (shared memory)
audio callback      copies, and nothing else
```

The engine leaves the audio callback. This is the decision on which the others rest. In the callback,
2.67 ms are there for everything, and nothing may be allocated. But a new sound has to be allocated:
all 24 sounds of a large text take 5 to 13 ms to build. In a worker that is 60 ms ahead, the same code does it with nothing missing in the music.

The compiler stays in its own worker, because its first run on a large example takes 42 ms, and
100 ms for the largest scores that are allowed.

There is **one player for the whole performance**. A change does not make a new one. So `.duck`, the room and the
limits on voices act on old and new notes together.

### The ring

- The engine renders blocks of 128 frames whatever the callback asks for, and stays 60 ms ahead. The
  error "Audio block size changed" goes away.
- The callback takes as many frames as it needs. If they are not there, it gives silence, counts
  the miss and **takes nothing**: the music is late from then on, and no note is lost. After a miss the engine
  stays 20 ms further ahead, up to 200 ms. The number of misses and the lead are shown with the
  other numbers about audio.
- The engine works in turns: take the messages, one step of preparing, one step of loading samples, render up to the lead. When there
  is nothing to do it sleeps on the shared memory for 5 ms at most, and then goes back to the
  event loop, so that messages arrive. This needs nothing that a browser of today lacks.
- **Pause** is a word in shared memory that the callback reads: it stops taking at once. Playing on
  takes the next frame. **Stop** starts a new run. What was rendered for the old run is never heard:
  the engine writes the frame at which the new run begins, and the callback jumps there.
- Frame numbers of what the engine reports (notes, values of signals) are numbers in the ring. The callback
  writes how far these are from the time of the audio context, and the page adds it. It changes only by a miss or a pause.
- Frame numbers are 32 bits and are compared by their difference, so that they may wrap after 12 hours.

### What is published, and when it counts

The score goes as today: numbers in a slot of shared memory, one publication at a time, and an answer. The
notes of an older score keep reading that score. What is new is a message with the same request number,
sent before it:

| Part | What it is |
|---|---|
| sounds | the text of the sounds, as written. The engine reads it with the same code as the compiler |
| effects | for each place: which effect, its values as they are written, what reads them, its ways, its section, what it plays into, and whether it needs filters |
| sections | the section of each part |

The engine then does three things, in this order.

1. **Prepare.** Read the sounds, compare, and build what is new, one sound or place in each turn while at least
   half of the lead is there. All allocation is here. Nothing that plays is touched.
2. **Decide.** At the start of a block, when all is built. The checks of today: arrangement, tempo, end and the number of reads. The reads of
   the voices that sound are counted by the sounds they play, those of the new notes by the new sounds. If the answer is no,
   what was prepared is dropped, and the old text goes on whole.
3. **Commit.** Exchange what was prepared for what is there. This only sets references, so a host that must not
   allocate can do it too.

Until the answer, the compiler gets no other slot. It then takes the newest text and not the ones in between,
as today. So there is at most one prepared change, and what it was compared with cannot have
changed in the meantime.

Both workers read the same text with the same code, one compiled to JavaScript and one to
WebAssembly. The publication says how many sounds it assumed and which controls each has. If the engine sees
others, that is an error in the program and is reported as one. The change is refused.

## Sounds

The number of a sound is its place in the text, as now. A catalog is a function of the text and nothing else,
so the two workers need no agreement about numbers and nothing has to be freed.

Which voices play it is a matter of the engine only. Each score that is installed has a table from the
number of a sound to a pool of voices. When a text changes, a sound gets

1. the pool of the sound with its name, if that has as many voices,
2. otherwise a pool that no sound uses and in which nothing sounds,
3. otherwise a new one.

If the pool has an equal graph already, nothing is done. Otherwise it gets the new graph, for the next note of each voice.
`VoicePool::set_patch` does that today, and nothing outside its tests uses it. It is divided into the part that builds and the part that sets.

So notes that ring out share their 12 voices only with the later notes of the same name. If all are taken, the
oldest gives way, as within one text. A pool that is not used and is silent gives its memory
back at the next change.

**Equal** means that the two compiled graphs have the same nodes, the same numbers and the same controls. It is not the text that is
compared: `reed` changes if `wide_saw`, which it uses, does, and a comment changes nothing. If two graphs that
are equal were taken for different ones, it would cost some milliseconds and nobody would hear it. The other way round would be a fault.

Built-in sounds and the sampler are not part of a change. They are the same objects for the whole performance.

## Effects

A place of the new text **is** a place of the old one if all of this is the same: the graph, whether it hums, its
section, and what it plays into. That last one is the mix, or a place that is itself the same. If several fit, the first
in the text is taken. So:

| Change | What goes on | What rings out |
|---|---|---|
| `x.echo(0.3)` to `x.echo(0.3).gain(0.5)` | the echo. Its level moves to 0.5 as at any step | |
| `x.echo(0.3)` to `y.echo(0.3)` | the echo, with other notes | |
| `x.echo(0.3)` to `x.echo(0.2)` | | the old echo |
| `x.echo(0.3)` to `x.crunch(2).echo(0.3)` | the echo | |
| `x.echo(0.3)` to `x.echo(0.3).crunch(2)` | | the old echo, not crunched |
| `x.echo(0.3)` to `x.echo(0.3).lpf(800)` | | the old echo, not filtered: a filter is part of the graph |
| a line with an effect is written above | the echoes below | |

One might say that in the fifth row the echo has not been changed. But what sounds would then go
through `crunch` from one sample to the next, and the law says that it plays to its end as the old text says.

Values in brackets that move, filters and levels after an effect are not in the graph. They are told by the
score that plays. A place that rings out is told nothing more and keeps the last values.

A voice knows the place that it plays into by its index in the table of the scheduler. This index stays while
the place lives. The table has, beside the places, the order in which they are rendered: each before the one
it plays into. A place that no score has any more is taken out when it is silent and no voice plays into it. Then nothing can wake it.

At most 64 places may ring out. If more would, the oldest ones go in 50 ms. That is the one exception to the law. It takes
65 changed effects that all still sound.

## The library

`Player::compile` takes the sounds of the text, if there are any, and `Cue` keeps them. `Cue::start` and
`Cue::replace` then change both. `HasEffects` goes away. `replace` prepares, decides and commits in one call. As now, it belongs to
the control thread. The worker uses the three parts one by one.

The sounds of a cue have to be the bank of the player with other sounds of a text. Another sampler or other built-in sounds are refused
as `IncompatibleCatalog`, as now.

## The editor

- The reader blanks the sounds and keeps all positions, so the score is edited as it is today. A wrapper around
  `Draft` keeps the whole text, takes the edits, and reads the sounds again only if an edit touches them.
- A mistake in a sound has a position in the whole text. It is shown there like one in the score.
- When the sounds change, the catalog is replaced. Now it can only grow, by the samples that the user adds. These keep their numbers,
  because samples and instruments are counted separately.
- Names of sounds, inputs and effects are completed from the catalog. The highlighter learns `sound`, `let`, `output` and what
  stands in the braces.
- A text without sounds takes the way it takes now, through the same code, with an empty list.

## Limits, and why

| Limit | Reason |
|---|---|
| 61 sounds, 64 places, 348 seconds of past in a text | as now |
| old and new past together: twice that | while one text rings out, the other plays. 128 MB in a browser tab |
| 60 ms ahead | measured, see below |

## What was measured

Three trials were built by different authors, and measured with the same programs on the same machine.

| | |
|---|---|
| One player that changes a sound, against the sum of two players with half of the notes each | the same to 2.5e-8, also with a sound that hears its past, and with room and delay. Changed one note early, the difference is 0.13 |
| Reading 24 sounds / building all 24 anew, WebAssembly | 2.4 to 6.4 ms / 5 to 13 ms |
| Building one sound with 2 s of past for 12 voices | 3 to 6 ms |
| The block after a change of all 24 | 0.2 to 0.6 ms of 2.67 |
| Misses at a lead of 46 ms or more, 24 sounds | none in Chromium 159, Firefox 159 and WebKit 27.2 |
| Misses at a lead of 23 ms | 121 in Firefox, which takes up to 32 ms at once. None in the others |
| From an edit to its sound | 0.09 to 0.15 s |
| With 8 other busy workers, at 60 ms | no miss. An edit is heard after 0.24 s |
| The page blocked for 500 ms | no miss |

Not tried: Safari itself, a tab in the background, recorded samples in the worker, a phone.

## Tests

Each is written before what it tests, and is shown to fail without it.

**The law, without a browser.** The output of one player that changes from text A to text B has to be the sum of two players: one with the notes of A
before the change, one with those of B after it. The sum needs no other implementation to compare with. Cases:

- a sound changed, added, removed, renamed, moved above another one; its inputs changed in number and order while a note
  follows one; two sounds that exchange their names; a sound named like a built-in one
- every row of the table of effects; an effect that hums; two equal effects of which one is removed; an effect in a song
- a change in each phase of a note: attack, held, released, over; a second change while the first still rings; a hundred
- `.duck` on both sides, where the sum has to be **different**, as one player ducks both

**Refusals.** After each kind of refusal the output is that of a player that was never asked, bit by bit.

**No allocation** in commit and in the blocks after it, measured as for the scheduler today, native and WebAssembly.

**The ring**, as a program without a browser: any order of writes and reads, miss, pause, stop in each of these states, wrap of the numbers.

**In the browser.** The text of #805 in the editor and on the command line, compared by samples. Quick edits of which some are
wrong: what sounds last is the last good text. A mistake is marked at its place, and the music goes on. A sound of the text and a recorded sample together.

## Order of building

Each step is complete by itself. What is not there yet is refused with its reason.

1. **The player changes sounds.** `set_patch` in two parts, equality of graphs, the table of pools, `compile` with sounds. Tested by the law.
2. **The player changes effects.** The table of places, which place is which, ringing out. `HasEffects` goes away.
3. **The engine in a worker.** The editor does the same as before. The ring, turns, pause and stop, times, samples, errors, and
   the programs that measure and replay playback. An ADR says why the engine is not in the callback.
4. **The editor reads sounds.** The message, prepare in turns, the wrapper around `Draft`, mistakes, names, colours. **The first goal plays.**
5. **The same text everywhere:** the comparison with the command line and the quick edits as tests that stay, and the documentation.

Steps 1 and 2 are first because the risk is in them and they need no browser. Step 3 depends on
neither of them and can be built and undone alone.

## Alternatives

- **A whole new engine for each change**, the old one ringing out beside it. This was one of the trials, and the part with the worker and the ring is
  from there. It obeys the law without any of the comparing. But `.duck` acts on half of the music during a change, wrong by up to 20 dB, quick edits took
  673 MB, and a limit on engines cuts the thirteenth tail.
- **Graphs as numbers in memory that was set aside**, with the engine in the callback. Nothing is allocated there. But all that a sound can be needs a second form and a
  second reader, and the memory is a limit that an author meets: it refused sounds that the command line plays. It paired sounds by number, so notes
  of other sounds took each other's voices.
- **A WebAssembly module for each sound.** The fastest sounds. But a second implementation of every node, about 5,000 lines, and a module has to be made in
  the callback. The idea that a place outlives its score is from there.
- **Changed sounds only after a restart.** Much smaller. It does not reach the goal: one changes a sound to hear the difference.
- **The score by message too**, as the engine is not in the callback any more, and no shared memory for scores. It would be less code. But the slots also
  decide which older scores are still read by notes, and refuse without a trace. Nothing that one hears depends on it, so it stays, and can be
  looked at by itself.
- **Fixed numbers for sounds, kept over changes.** Then the voices need no table. But the numbers depend on the history, both workers have to agree on it, and numbers have
  to be freed and refused.
- **Going on with a changed effect**, with its old past in the new graph. It is what a pedal does when its knob is turned. But a past belongs to a graph with the same `self`, and what sounds would change under
  the hand of somebody who only writes.

## What would show that this is wrong

- An author changes a sound under a long note and thinks that the change was lost.
- `.echo(0.3)` to `.echo(0.2)` is heard as two echoes that disturb each other, and not as a change.
- The ring misses in a browser or on a machine that people use, though the lead has grown.
- A sum in the tests of the law differs for a reason that is not `.duck`, the master or a voice that gave way.
- Preparing a real text takes longer than the lead, so that a change comes late.
