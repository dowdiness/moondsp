# Sounds in the browser editor

- **Status:** Design, reviewed once and changed. Steps 1 and 2 are built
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

**A note that has started is never changed.** It is played to its end as the old text says. A note that
starts later is played as the new text says.

**An effect stays the same effect as long as nobody touches it.** It is one thing for old and new notes, as it is for
all notes of a phrase. When its call or the sound behind it is changed or taken away, it gets no new notes, and rings out as the old text says.

The beat goes on, nothing is cut, and nothing is faded in or out. From this follow:

1. A sound that is changed is heard from its next note.
2. An effect that is not touched keeps its past. Changing the notes before it, the lines around it or the
   methods after it does not touch it. `.echo(0.3)` that becomes `.echo(0.3).gain(0.5)` is the same echo at another level, tail included,
   because `.gain` after an effect is about the whole.
3. `.echo(0.3)` that becomes `.echo(0.2)` is another echo. It starts beside the old one with an empty past, so the
   pitch of the old echoes does not bend. The old one still hears its old notes and keeps following its old score:
   in `.echo(0.3).gain("1 0")` its tail goes on being cut in the same rhythm.
4. An effect that hums and is taken away goes on until the last old note in it is over, and then stops in the 5 ms that it always takes.
5. A text with a mistake changes nothing. The last good text goes on, and the mistake is
   shown at its place, in the sounds or in the score.
6. Sounds, score and effects change together, at the same sample. No note is heard with the sounds of one text
   and the score of another.

`.duck`, the two sends and the master chain are shared by all. They hear old and new notes together, and their settings change at once, as today.

A song whose sections are arranged differently still asks for a restart, as today. This is about
the score and not about its sounds, so it is not changed here.

## Where it runs

```text
page          editor, marks, controls
   | wire of the text                            ^ mistakes, receipts, positions
compiler worker     reads the text, compiles the score, lists the effects
   | one message: score as numbers, effects, text of the sounds
engine worker       one player. Prepares sounds between blocks, renders ahead
   | ring of samples (shared memory)
audio callback      copies, and nothing else
```

The engine leaves the audio callback. This is the decision on which the others rest. In the callback,
2.67 ms are there for everything, and nothing may be allocated. But a new sound has to be allocated:
all 24 sounds of a large text take 5 to 13 ms to build. In a worker that is 60 ms ahead, the same code does it with nothing missing in the music.

The compiler stays in its own worker: a run on one of the examples takes 5 to 57 ms, and about 100 ms for the largest scores that are allowed.

There is **one player for the whole performance**. A change does not make a new one. So `.duck`, the room and the
limits on voices act on old and new notes together.

### The ring

- The engine renders blocks of 128 frames whatever the callback asks for, and stays 60 ms ahead. The
  error "Audio block size changed" goes away.
- The callback takes as many frames as it needs. If they are not there, it gives silence, counts
  the miss and **takes nothing**: the music is late from then on, and no note is lost. After a miss the engine
  stays 20 ms further ahead, up to 200 ms. The number of misses and the lead are shown with the
  other numbers about audio.
- The engine works in turns: one step of preparing, one step of loading samples, render up to the lead, sleep on the shared memory
  for 5 ms at most, and go back to the event loop with a message to itself, so that others arrive.
- **Pause** is a word in shared memory that the callback reads: it stops taking at once. Playing on
  takes the next frame. **Stop** starts a new run. What was rendered for the old run is never heard:
  the engine writes the frame at which the new run begins, and the callback jumps there. A change that waits or is prepared for the old run is
  dropped and answered as expired.
- Frame numbers of what the engine reports (notes, values of signals) are numbers in the ring. The callback
  writes how far these are from the time of the audio context, and the page adds it. It changes only by a miss or a pause.
- Frame numbers are 32 bits and are compared by their difference, so that they may wrap after 12 hours.

### One message, one way in

Scores reach the engine today through 12.9 MB of shared memory with 131 slots, grants and answers. It was made because the
audio callback must not allocate. The engine is not there any more, so its reason is gone, and it would now be in
the way: it is made for a fixed set of voices and carries no effects. It is removed, and with it `ScoreChannel` and `Stream`, the second way to install a score
beside the `Cue` of the library. The browser then does what every other host does, and what is
tested without a browser is what plays in it.

The compiler worker sends the engine one message for each text:

| Part | What it is |
|---|---|
| score | the numbers of the compiled score, which today are written to a slot |
| effects | for each place: the identity of its call, which effect, its values, what reads them, its ways, its section, what it plays into, whether it needs filters |
| sounds | the text of the sounds. The engine reads it with the same code as the compiler |
| samples | the names of the recorded samples that the user added, in order. Their data goes another way, as today |
| number, run, whether to restart | as today |

A message is there as a whole or not at all. The engine keeps one change that it prepares and one that waits. A newer one takes the place of the
one that waits, which is answered as superseded. So a fast typist cannot keep the engine from ever finishing one.

1. **Prepare.** Read the sounds, compare, and build what is new, one sound or place in each turn while at least
   half of the lead is there. Nothing that plays is touched.
2. **Decide**, between two blocks, also while paused. The checks of today: arrangement, tempo, end and the number of reads. The reads of what sounds are counted by
   the score that it follows, those of what is to come by the new one. If the answer is no,
   what was prepared is dropped, and the old text goes on whole.
3. **Commit**, in the same moment. Notes that were already taken from the old score for the first sample of the next block start first, on the old sounds.
   Then sounds, effects and score are exchanged.

Only the engine writes, in one thread, so nothing can come between decide and commit. What was prepared is compared with what is installed. If a start or a
stop came in between, it is compared again. A score that is taken while nothing plays brings its sounds at once, as there
is no note that could come between.

None of this happens in an audio callback, so all of it may allocate. For a host of the library the rule stays as it is: `compile`, `start` and `replace` belong to the
control thread.

Both workers read the same text with the same code, one compiled to JavaScript and one to
WebAssembly. The message says which controls each sound was compiled with. If the engine sees
others, that is an error in the program and is reported as one, and the change is refused.

## Sounds

The number of a sound is its place in the text, as now. A catalog is a function of the text and nothing else,
so the two workers need no agreement about numbers and nothing has to be freed.

Which voices play it is a matter of the engine only. When a text changes, a sound gets the pool of the one with its name, if that
has as many voices and the same body, and otherwise a new one. The pools are then put in the order of the numbers. Those that no sound
uses any more stand behind them until they are silent.

If the pool has an equal graph already, nothing is done. Otherwise it gets the new graph, for the next note of each voice.
`VoicePool::set_patch` does that today, and nothing outside its tests uses it. It is divided into the part that builds, which can wait for its turn, and the part that sets.

What the scheduler keeps for each pool was made once: which controls it has, its rows of notes, its reservations of reads, and the size of a row. It moves with
the pool. A note that sounds keeps the controls, the score and the keys that it started with. So sounds may be moved, get their inputs in another
order, or exchange their names under it.

Notes that ring out share their 12 voices only with the later notes of the same name. If all are taken, the
oldest gives way, as within one text. A pool that is not used and is silent is given
up at the next change.

At most 64 sounds that are not in the text any more may ring out, with 348 seconds of past together. If there would be more,
the notes of the oldest ones end at once, as a note does whose voice is taken by another.

**Equal** means that the two compiled graphs have the same nodes, the same numbers and the same controls. It is not the text that is
compared: `reed` changes if `wide_saw`, which it uses, does, and a comment changes nothing. The number of a sound is part of the names of
its own controls. So a sound with inputs that moves down, because one is written above it, is built again. That costs a part of a millisecond and nobody hears it. To take different
graphs for equal ones would be a fault.

Built-in sounds and the sampler are not part of a change. They are the same objects for the whole performance.

## Effects

Each call of an effect that is written in the score has an identity that lives through edits. `signal` has one today, for the marks in the editor:
the draft keeps it while its text is not touched, wherever the text around it goes. Calls of effects get the same.
It also has to live through a mistake. Whoever types `.crunch(2)` in front of `.echo(0.3)` writes `.cru.echo(0.3)` on the way, where the
echo cannot be read. So the draft remembers a call that nobody touched until it can be read again.

A place of the new text **is** a place of the old one if it comes from the same call, has the same graph, and plays into the same: the mix, or a place that is itself the
same. If one call makes several places, as with `let p = x.echo(0.3); stack(p, p)` or `.jux`, the first is the first and the second the second. So if `.jux` is
taken away, the echo of the left ear goes to the middle and that of the right one rings out.
So:

| Change | What goes on | What rings out |
|---|---|---|
| `x.echo(0.3)` to `x.echo(0.3).gain(0.5)` | the echo, at its new level | |
| `x.echo(0.3)` to `y.echo(0.3)` | the echo, with other notes | |
| `x.echo(0.3)` to `x.crunch(2).echo(0.3)` | the echo | |
| `c.echo(0.3)` is written above `x.echo(0.3)` | the echo of `x`. That of `c` is new | |
| `x.echo(0.3)` to `x.echo(0.2)`, or `"0.3 0.2"` to `"0.3 0.1"` | | the old echo |
| the 0.6 in `sound echo` becomes 0.7 | | all old echoes |
| `x.echo(0.3)` to `x.echo(0.3).crunch(2)` | | the old echo, not crunched |
| `x.echo(0.3)` to `x.echo(0.3).lpf(800)` | | the old echo, not filtered |
| the whole text is replaced | | all of them |

One might say that `.crunch(2)` or `.lpf(800)` after an echo do not touch it. But `crunch` and `.lpf` change the sound itself, and what is on its way would go
through them from one sample to the next. `.gain` only moves a level, in the 2.7 ms that every step takes.

A host of the library that gives a text without a history has no identities. Then each effect is a new one, and the old ones ring out.

A place that rings out goes on reading its old score: its values, its filters, its level. Reading a place needs the numbers of a score and the clock, which goes on. So the old
score is kept as long as one of its places can be heard, and the reads count as those of its notes do. That its section plays no longer wakes it. Only notes and other places do.

A voice holds the input that it plays into, and a place holds the place that it plays into. So nothing has to be numbered anew when places come and go.
The scheduler has the places of the score that plays, and behind them those of earlier scores that ring out, with their scores. It renders from the earliest score to
the latest, as an old place can play into one that goes on, but never the other way. A place that rings out is given up at the next change if it is silent and no voice and no
other place plays into it. Then nothing can wake it.

At most 64 places may ring out, with 348 seconds of past together. If there would be more, the oldest ones fade out in 50 ms. That is the one exception. It takes
65 changed effects that all still sound, or three changes of `.echo(80)`.
Those that have faded out are given up at the next change, so until then they come on top of the limit.

## The library

`Player::compile` takes the sounds of the text, if there are any, and `Cue` keeps them. `Cue::start` and
`Cue::replace` then change both. `HasEffects` goes away. `replace` prepares, decides and commits in one call. The worker uses the three parts one by one.
In the scheduler, a score carries its sounds and effects, and an `Exchange` is that score with all of it made. So none of the three can be exchanged without the others.
A sound that makes no voices is refused when the score is compiled, as an effect is. A cue can also be made from the numbers
of a score that was compiled elsewhere, which is what the message brings.

The sounds of a cue have to be the bank of the player with other sounds of a text. Another sampler or other built-in sounds are refused
as `IncompatibleCatalog`, as now.

## The editor

- The reader blanks the sounds and keeps all positions, so the score is edited as it is today. A wrapper around
  `Draft` keeps the whole text, takes the edits, and reads the sounds again only if an edit touches them.
- A mistake in a sound has a position in the whole text. It is shown there like one in the score.
- An edit in the sounds does not touch the identities in the score, and one in the score does not touch the sounds.
- When the sounds change, the catalog is replaced. Now it can only grow, by the samples that the user adds. These keep their numbers,
  because samples and instruments are counted separately.
- Names of sounds, inputs and effects are completed from the catalog. The highlighter learns `sound`, `let`, `output` and what
  stands in the braces.
- A text without sounds takes the way it takes now, through the same code, with an empty list.

## Limits, and why

| Limit | Reason |
|---|---|
| 61 sounds, 64 places, 348 seconds of past in a text | as now |
| 64 places and 348 seconds of past that ring out | while one text rings out, the other plays |
| 64 sounds and 348 seconds of past that ring out | the same. 192 MB in a browser tab with those of the text and the places, and more for notes that still sound as the sound of their name was before |
| 60 ms ahead | measured, see below |

## What was measured

Three trials were built by different authors, and measured with the same programs on the same machine.

| | |
|---|---|
| One player that changes a sound, against the sum of two players with half of the notes each | the same to 2.5e-8, also with a sound that hears its past, and with room and delay. Changed one note early, the difference is 0.13 |
| Reading 24 sounds / building all 24 anew, WebAssembly | 2.4 to 6.4 ms / 5 to 13 ms |
| Building one sound with 2 s of past for 12 voices | 3 to 6 ms |
| The block after a change of all 24 | 0.2 to 0.6 ms of 2.67 |
| Comparing an example with itself and taking it, in the engine | 0.05 to 0.5 ms, once 5 ms |
| Misses at a lead of 46 ms or more, 24 sounds | none in Chromium 159, Firefox 159 and WebKit 27.2 |
| The same with a worker that goes back to the event loop in each turn, as above | none either. A message is there and back in 4 to 5 ms, at most 19 |
| Misses at a lead of 23 ms | 121 in Firefox, which takes up to 32 ms at once. None in the others |
| From an edit to its sound | 0.09 to 0.15 s |
| With 8 other busy workers, at 60 ms | no miss. An edit is heard after 0.24 s |
| The page blocked for 500 ms | no miss |

The lines about busy workers and the blocked page are from a worker that did not go back to the event loop.

Not known: Safari itself, recorded samples in the worker, a phone, and a tab in the background. For the last, three ways to hide the page of a test browser were tried, and
the page went on saying that it was visible. It has to be tried by hand in step 3.

## Tests

Each is written before what it tests, and is shown to fail without it.

**Notes, without a browser.** The output of one player that changes from text A to text B has to be the sum of two players: one with the notes of A
before the change, one with those of B after it. The sum needs no other implementation to compare with. Cases:

- a sound changed, added, removed, renamed, moved above another one; its inputs changed in number and order while a note
  follows one; two sounds that exchange their names; a sound named like a built-in one
- a change in each phase of a note: attack, held, released, over; for a note that starts on the first sample after the change; a second change while the first still
  rings; a hundred
- `.duck` on both sides, where the sum has to be **different**, as one player ducks both

**Effects.** What rings out is checked by the sum, as old and new effects are apart. What goes on is checked against one text that needs no
change, as its notes and values take the step by themselves: `x.echo(0.3)` that becomes `x.echo(0.3).gain(0.5)` against `x.echo(0.3).gain("1 0.5")`, and `x.echo(0.3)` that becomes
`y.echo(0.3)` against one phrase with the notes of both. Each row of the table is a case, and also: an effect that bends the sum of its notes; one that hums, under a long note;
`.gain("1 0")` after an effect that rings out; the outer of two effects changed while the inner is silent between two echoes; two equal effects of which one is removed; `.jux`, `.every`, sections of a song.

**States.** A change while paused, before the first start, after the end of a song, while samples load; a stop and a start between prepare and commit.

**Refusals.** After each kind of refusal the output is that of a player that was never asked, bit by bit.

**The ring**, as a program without a browser: any order of writes and reads, miss, pause, stop in each of these states, wrap of the numbers.

**In the browser.** The text of #805 in the editor and on the command line, compared by samples. Quick edits of which some are
wrong: what sounds last is the last good text. A mistake is marked at its place, and the music goes on. A sound of the text and a recorded sample together.

## Order of building

Each step is complete by itself. What is not there yet is refused with its reason.

1. **The player changes sounds.** `set_patch` in two parts, equality of graphs, pools that come and go, `compile` with sounds. **Built.** About 700 lines, half of them tests.
2. **The player changes effects.** Identities of calls, the table of places, ringing out with the old score. `HasEffects` goes away. **Built.** About 1,200 lines, half of them tests.
3. **The engine in a worker.** The editor does the same as before. The ring, turns, pause and stop, times, samples, errors, the score as a message, and
   the programs that measure and replay playback. The arena, its specification and its tests are removed. An ADR says why the engine is not in the callback. About 1,200 new lines, and 2,000 that go.
4. **The editor reads sounds.** The text of the sounds and the effects in the message, prepare in turns, the wrapper around `Draft`, mistakes, names, colours. **The first goal plays.** About 700 lines.
5. **The same text everywhere:** the comparison with the command line and the quick edits as tests that stay, and the documentation. About 300 lines.

Steps 1 and 2 are first because they need no browser, and the browser uses exactly what they build. The risk of step 3, whether the ring holds, was measured beforehand.

## Alternatives

- **A whole new engine for each change**, the old one ringing out beside it. This was one of the trials, and the part with the worker and the ring is
  from there. It obeys both rules without any comparing. But `.duck` acts on half of the music during a change, wrong by up to 20 dB, quick edits took
  673 MB, and a limit on engines cuts the thirteenth tail.
- **Graphs as numbers in memory that was set aside**, with the engine in the callback. Nothing is allocated there. But all that a sound can be needs a second form and a
  second reader, and the memory is a limit that an author meets: it refused sounds that the command line plays. It paired sounds by number, so notes
  of other sounds took each other's voices.
- **A WebAssembly module for each sound.** The fastest sounds. But a second implementation of every node, about 5,000 lines, and a module has to be made in
  the callback. The idea that a place outlives its score is from there.
- **Changed sounds only after a restart.** Much smaller. It does not reach the goal: one changes a sound to hear the difference.
- **Scores go on through shared memory**, and only sounds and effects as a message. Less to change. But then there are two ways to install a score, one of them only in the browser, two things
  that have to be joined again by a number, and an arena that has to learn about voices that come and go.
- **Which effect is which by order**, the first equal one in the text. No identities are needed. But `c.echo(0.3)`, written above, would take the echo of `x`, and the level after it too.
- **Fixed numbers for sounds, kept over changes.** Then the voices need no table. But the numbers depend on the history, both workers have to agree on it, and numbers have
  to be freed and refused.
- **Going on with a changed effect**, with its old past in the new graph. It is what a pedal does when its knob is turned. But a past belongs to a graph with the same `self`, and what sounds would change under
  the hand of somebody who only writes.

## What would show that this is wrong

- An author changes a sound under a long note and thinks that the change was lost.
- `.echo(0.3)` to `.echo(0.2)` is heard as two echoes that disturb each other, and not as a change.
- Somebody touches a call without changing it, or types a value digit by digit, and is surprised by echoes that start anew.
- The ring misses in a browser or on a machine that people use, though the lead has grown.
- A sum in the tests differs for a reason that is not `.duck`, the master or a voice that gave way.
- Preparing a real text takes longer than the lead, so that a change comes late.
