# Sounds in the browser editor

- **Status:** Built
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
page             editor, marks, controls. The only one that says play or pause
   | wire of the text                 ^ mistakes
compiler worker  reads the text and compiles the score
   | the score as numbers, and the text of the sounds
engine worker    one player. Takes the change between two blocks, renders ahead
   | ring of samples (shared memory)  ^ receipts, notes, values of signals
audio callback   copies, and nothing else
```

The engine leaves the audio callback. This is the decision on which the others rest. In the callback,
2.67 ms are there for everything, and nothing may be allocated. But a new sound has to be allocated:
all sounds of a large text take 5 to 30 ms to build. In a worker that is 60 ms ahead, the same code does it with nothing missing in the music.

**Both workers run the same WebAssembly program**, the one that has the engine. The compiler has a player in it that never plays. It is there to say what a score is compiled for.
So nothing can be read in two ways, and the numbers that pass between them need no version and no second description. The page keeps the reader that is compiled to JavaScript,
as an editor has to ask it without waiting: for marks, mistakes and completion.

The compiler stays in its own worker. A large text takes 20 to 40 ms to read and compile in one piece, and the engine cannot render meanwhile.

There is **one player for the whole performance**. A change does not make a new one. So `.duck`, the room and the
limits on voices act on old and new notes together.

### The ring

The engine and the callback share a ring of sound and these words. The ring has room for twice the longest lead at the rate of the audio, for what is left of the old run and the beginning of a new one: 32,768 frames at 48 kHz, and 131,072 at 192 kHz. Each word has one writer:

| Written by | Word | What it says |
|---|---|---|
| page | `wanted` | the number of the run that is to be heard, or 0 for silence |
| page | `stopped` | the run that was stopped last. A stop may be over before the callback comes, and it has to know of it |
| engine | `run`, `begin` | the run that can be heard, and its first frame |
| engine | `written` | the frame up to which there is sound |
| callback | `heard`, `next` | the run that it is in, and the frame that it takes next |
| callback | `late` | how far the frames of the audio context are ahead of those of the ring |
| callback | `misses` | how often sound was due and was not there |

- The engine renders blocks of 128 frames whatever the callback asks for, and stays 60 ms ahead. The
  error "Audio block size changed" goes away.
- The callback takes as many frames as it needs. If they are not there, it gives silence, counts
  the miss and **takes nothing**: the music is late from then on, and no note is lost.
- **A start** makes a new run. The page counts them, sends the number with the text, and writes it to `wanted` at once. The engine renders the first 60 ms behind what the old run has left, and tells nobody until they are whole.
  Then it writes `begin`, `run` and `written`, in this order, and the callback reads `written` before `run`. So it never takes a frame of the new run for one of the old. It jumps to `begin` when it sees the run that is wanted. The rest of the old run is never heard.
- Until there is another run the old one goes on, if it was sounding. After a stop it was not, so nothing of it comes back. If it has no more frames, there is silence and no miss.
- **Pause** writes 0, and playing on writes the number of the run again. The player is not told, so pause works while it is busy, and a change that comes
  while paused is taken like any other. What was rendered before it, 60 ms, is still heard first.
- **Stop** is a pause after which the page asks for a new run, and says that nothing of the old ones may be heard again. The page drops a text that still waits with it.
- **A start that is refused** gives the old run back, if it was sounding. A run may have several texts on their way, and there may be several runs. A run is given up only when all its texts are refused, as any of them may have begun it. **A text that comes before any start** begins a run that is paused.
- **A miss** is counted when sound that was heard stops, though it is still wanted. So a start, a pause and a long silence count none, or once.
- When the sound stops in the middle of the music, by a pause, a miss or a jump, the last value goes to 0 within one block, so that it does not click. When it goes on, the first
  block fades in. The first block of a run never does, as that would take the edge off a drum.
- Frame numbers are 32 bits and are compared by their difference, so that they may wrap after 12 hours. A start goes on counting where the last run ended that could be heard. A run that is overtaken before that gives its frames to the next one.

The page wants to know when a note is *heard*. What the engine reports has the frame of the ring, up to 60 ms before it is heard, and the number of its run. The page leaves it until
the callback has taken that frame in that run. The frame and `late` are then its time. What belongs to a run that is no more is dropped. The position of the music and the end of a song come the same way,
so "Ended" is shown when the end is heard and not 60 ms before.

**The lead follows what is needed.** After a miss it is 20 ms longer, up to 200 ms, until the audio is closed. The status line says how often the sound broke off.

The engine works in turns: fill the ring up to the lead, do one piece of what a message asks for, and again. When there is nothing to do it sleeps on a word of the shared memory for a few milliseconds. Whoever sends it a
message counts that word up, so that it wakes and goes back to its event loop. This is the one word with several writers, and they add.

If the engine fails, its worker reports it, the callback gives silence and the page says so, as it does today for the audio callback. It is not taken for a miss.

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
| text | the whole text. The engine reads the sounds in it with the same code as the compiler |
| samples | the names of the recorded samples that the user added, in order. Their data goes another way, as today |
| number, and for a start the number of its run | what a receipt and a report name |

A message is there as a whole or not at all, and **the engine finishes it before it takes the next**: it makes the cue and calls `Cue::start` or `Cue::replace`. So nothing has to be compared again or dropped.
If the cue says no, the old text goes on whole.

**The music goes on while a change is made.** A change that makes everything anew takes longer than is safe: 29 sounds that use one helper of 16 saws took 30 ms, once 65. Half of it was that the same graph was worked out once for each
of the 12 voices. It is now worked out once for each sound, and only the state is made for each voice. 14 ms are left, 21 at worst. That is not enough either, as a slower machine takes a multiple of it, and 30 ms of lead missed in two browsers.
So `start` and `replace` take a function that they call after each sound and each effect that they had to make. The engine fills the ring in it. What plays is not touched until the last step takes all at once.
Longer than one sound the ring never waits.

A start goes the same way as the texts, through the compiler. A start without a text plays the last one from its beginning, as after the end of a song.
The page sends the compiler one text at a time and keeps the newest one that waits, as today. The one that it takes the place of is answered as superseded.

**A recorded sample that is not there yet** is as today: the music plays, and the sample is heard from the moment at which it arrives. `Cue::start` and `Cue::replace` refuse such a text today, because a program can load first. So a player is told
when it is made whether missing samples are refused or silent. The data goes from the page to the engine directly, in pieces between two blocks, with the receipts that there are now.

A score is compiled elsewhere, and yet nothing of it may be trusted less: the limits are checked by the compiler with the same player that the engine has. What depends on what plays, the arrangement, the tempo, the end and the reads of notes that ring out, is
checked by the engine.

None of this happens in an audio callback, so all of it may allocate. For a host of the library the rule stays as it is: `compile`, `start` and `replace` belong to the
control thread.

### The memory for the past

`.ago` needs memory for the longest time that it can be asked for: 3 to 6 ms to make it for 12 voices of 2 seconds, 41 ms for one echo of 170 seconds, which is a quarter of a millisecond for each second. It is made whole, with the sound, as now.

A trial made it in pieces of 32,768 samples when they were first written to. Then it takes no time in a change, and `.echo(170)` was heard after 74 ms and not after 128 to 177. But then every host pays for it, as each sample is
looked for in two steps: a block is written in 715 to 778 ns and not in 403 to 466, in WebAssembly. `process` would allocate, or else something would have to walk over all lines before each block. That is a lot for texts that hardly anyone writes.

So it is left out. The case "sounds and effects with a long past, changed every half second" was measured again in step 4: nothing is missing in it on a quiet machine in Chromium and Firefox, and such a change is heard
after 107 to 116 ms and not after 74 ([record](../performance/2026-12-29-the-engine-in-a-worker.md#long-pasts-changed-while-they-play)). With all cores busy it misses 1 to 4 times, and then the engine is further ahead. That is not enough to let every text pay.

## Sounds

The number of a sound is its place in the text, as now. A catalog is a function of the text and nothing else,
so the two workers need no agreement about numbers and nothing has to be freed.

Which voices play it is a matter of the engine only. When a text changes, a sound gets the pool of the one with its name, if that
has as many voices and the same body, and otherwise a new one. The pools are then put in the order of the numbers. Those that no sound
uses any more stand behind them until they are silent.

If the pool has an equal graph already, nothing is done. Otherwise it gets the new graph, for the next note of each voice.
`VoicePool::set_patch` does that today, and nothing outside its tests uses it. It is divided into the part that builds and the part that sets, so that a change that is refused has touched nothing.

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
`Cue::replace` then change both. `HasEffects` goes away. `replace` prepares, decides and commits in one call, and the worker calls it like any other host.
In the scheduler, a score carries its sounds and effects, and an `Exchange` is that score with all of it made. So none of the three can be exchanged without the others.
A sound that makes no voices is refused when the score is compiled, as an effect is. A cue can also be made from the numbers
of a score that was compiled elsewhere, which is what the message brings.

The sounds of a cue have to be the bank of the player with other sounds of a text. Another sampler or other built-in sounds are refused
as `IncompatibleCatalog`, as now.

## The editor

- `Draft` keeps the whole text. It gets a function that reads what stands above the score and gives it the score and
  what that can name, so Mini knows nothing about sounds. The score has spaces in their place, and all positions stay.
  The package `instrument/text` has the function. The command line and the player of the page read a text through it too, so all say the same.
  A wrapper around `Draft` was planned instead. It would have needed edits, versions and diagnostics of its own, twice the same thing.
- The sounds are read at every edit. For a text of 1,300 characters that is 0.5 to 2 of the 6 ms that an edit takes, not in the thread of the page. To remember them
  would be a second state for little.
- While a sound has a mistake, nobody knows where the score begins. So it is not read, and all that is known of it moves with the edits. When the mistake is gone, everything in it is what it was, and
  the notes that play can be found in the text all the time. A text that is too long is not read either, and it is the same with it.
- The first letters of a new sound, up to its bracket, are no sound yet. Right above the score they are a mistake in the score, as any other word there. Its notes are still found, but
  not those that it names with `let`: what is wrong could have changed the name ([ADR-0018](../decisions/0018-playback-visualization-origin-truth.md)).
- Whoever writes a new sound above others begins with one letter, which is no sound. Braces tell that a sound stands below it: no score has any. So that is a mistake above the score, and the names of the others stay.
- A mistake in a sound has a position in the whole text. It is shown there like one in the score.
- An edit in the sounds does not touch the identities in the score, and one in the score does not touch the sounds.
- When the sounds change, the catalog is made anew from the samples that the user added and the sounds. The samples keep their numbers,
  because samples and instruments are counted separately. A sound with the name of such a sample is a mistake in the sound, as on the command line.
  The page refuses to add a sample with the name of a sound of the text.
- The page gets the last text above the score that had no mistake, and reads it for the names. It changes the completion, the phrase controls and the list of sounds only if a name or a value of one is new,
  not at each letter in a sound.
- Names of sounds, inputs and effects are completed from the catalog. In a sound nothing is completed yet.
- For the highlighter a sound is only words and brackets, in nodes of their own. So the knobs, the layout and the phrase controls, which look for calls and methods, find none in it.
  A bracket that is not closed takes the score with it, whose controls are gone until it is. The editor closes each one that is written.
- A preview of a sound of the text plays it as it is written at that moment. It is made anew each time, as there is no end to what is written.
- A text without sounds takes the way it takes now, through the same code, with an empty list.

## Limits, and why

| Limit | Reason |
|---|---|
| 61 sounds with those of the bank, so 33 in a text of the editor, 64 places, 348 seconds of past in a text | as now |
| 64 places and 348 seconds of past that ring out | while one text rings out, the other plays |
| 64 sounds and 348 seconds of past that ring out | the same. 192 MB in a browser tab with those of the text and the places, and more for notes that still sound as the sound of their name was before |
| 60 to 200 ms ahead | measured, see below |

## What was measured

Three trials were built by different authors before steps 1 and 2, and four more before step 3. Those of one round were measured with the same programs on the same machine.

| Before steps 1 and 2 | |
|---|---|
| One player that changes a sound, against the sum of two players with half of the notes each | the same to 2.5e-8, also with a sound that hears its past, and with room and delay. Changed one note early, the difference is 0.13 |
| Reading 24 sounds / building all 24 anew, WebAssembly | 2.4 to 6.4 ms / 5 to 13 ms |
| Building one sound with 2 s of past for 12 voices / an echo of 170 s | 3 to 6 ms / 41 ms |
| Comparing an example with itself and taking it, in the engine | 0.05 to 0.5 ms, once 5 ms |

The four before step 3 used the player of steps 1 and 2 and asked where it should run: **S** with a compiler worker, an engine worker and a ring of 60 ms, **T** in the audio callback
with every change cut into slices of 0.4 ms, **U** with one worker that reads, compiles and plays, **V** far ahead, and computing again from a kept state at an edit. One program that belonged to none of them
recorded what each sent to the speakers, in Chromium 159, Firefox 159 and WebKit 27.2 of Playwright on Linux with 8 cores. "Large" is a score at 99% of the limit for compiled size.

| | S | T | U | V |
|---|---|---|---|---|
| The same as the command line, without edits and after five kinds of them, three browsers | yes | yes | yes | yes |
| From an edit to its sound, median, small text, ms | 69 to 80 | 11 to 27 | 109 to 111 | 37 to 45 |
| The same, large text, ms | 118 to 151 | 64 to 220 | 152 to 243 | 121 to 220 |
| Large text, 5 edits a second, nothing else running | whole | whole | whole | whole |
| One core, nothing changes | 9 to 23% | 9 to 17% | 12 to 40% | 20 to 51% |

- **Long pasts in S**, changed 20 times in 10 seconds: `.echo(170)` was heard after 128 to 177 ms, 12 sounds with 2 s of past after 142 to 264 ms. Chromium missed 2 times in each, 21 and 29 ms together. Firefox did not miss.
  With the past made as it fills: 73 to 76 and 88 to 128 ms, without a miss in Chromium and Firefox. One run each.
- **Working out each graph once**, measured after the trials: `replace` of 29 sounds that use a helper of 16 saws took 30 ms, at worst 45 to 65, and takes 14 to 15, at worst 17 to 21. Reading the sounds of that text takes 2 to 5 ms.
- **T** stops in Firefox for about 50 ms every 4 seconds while 24 sounds change ten times a second: its garbage collector runs in the callback.
- **The text alone** as the message of S, compiled in the engine worker: misses in all three browsers on an idle machine.
- **The compiler in JavaScript** took 77, 113 and 367 ms for a long text in Chromium, Firefox and WebKit, and in WebAssembly 42, 40 and 27 ms.
- **A lead of 45 ms** was enough on an idle machine. At 30 ms Chromium and Firefox missed. Firefox takes up to 32 ms at once.
- **With 8 other busy workers** only Chromium never missed at 60 ms. Firefox lost up to 0.1 s in some runs. The runs differ too much to compare the trials by them.
- **The page blocked** for 500 ms: no miss in Chromium and Firefox.
- The WebKit of Playwright stands still for 0.3 to 0.7 s shortly after some starts, also on a page without an engine. So its misses say nothing about Safari.

The numbers of the trials and of the last point are kept in [a record](../performance/2026-12-29-the-engine-in-a-worker.md).

Built in no trial: the edges where sound stops and goes on, a sample that a user adds, an engine that fails. Not known: Safari itself, a phone, and a tab in the background. The recorded ones of moondsp were right in all three browsers. For the tab, three ways to hide the page of a test browser were tried, and
the page went on saying that it was visible. These have to be tried by hand in step 3. In WebKit, 12 sounds that begin at once missed three times in the first second. The start has to be looked at when it is built.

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

**States.** A change while paused, before the first start, after the end of a song, while samples load.

**Refusals.** After each kind of refusal the output is that of a player that was never asked, bit by bit.

**The ring**, as a program without a browser: the callback comes between any two writes of the engine and the page. A start, a stop, a pause and a miss in each state of the others; two starts before the callback comes once; a pause during a start; an old run
that has no more frames; wrap of the numbers. What is heard is the music of each run, whole and in order, but for the edges where it stops and goes on. After a stop nothing of the old run is heard. No note is told that was not heard.
The rules of trial S have to fail in it: there the engine said "play" at a start, and a pause at that moment was lost.

**A change in steps.** A player that renders between any two sounds and effects of a change gives, bit by bit, what one gives that is changed in one call at the end.

**In the browser.** The text of #805 in the editor and on the command line, compared by samples. Quick edits of which some are
wrong: what sounds last is the last good text. A mistake is marked at its place, and the music goes on. A sound of the text and a recorded sample together.

## Order of building

Each step is complete by itself. What is not there yet is refused with its reason.

1. **The player changes sounds.** `set_patch` in two parts, equality of graphs, pools that come and go, `compile` with sounds. **Built.** About 700 lines, half of them tests.
2. **The player changes effects.** Identities of calls, the table of places, ringing out with the old score. `HasEffects` goes away. **Built.** About 1,200 lines, half of them tests.
3. **The engine in a worker.** **Built.** The editor does the same as before. In this order: each graph worked out once; a change that lets the host render in between; a cue from numbers; the ring; the two workers; the editor, the preview of sounds and the
   programs that measure and replay playback, all at once; then the arena, its specification, its tests and its check in CI are removed, with `ScoreChannel`, `Stream`, the warm-up worker and the two processors that only measure. The old way stays until the new one plays everything. An ADR says why the engine is not in the callback. About 1,500 new lines, and 2,000 that go.
4. **The editor reads sounds.** **Built.** The text of the sounds and the effects in the message, a `Draft` of the whole text, mistakes, names, colours, previews. **The first goal plays.** The long pasts are measured. About 900 lines, half of them tests.
5. **The same text everywhere.** **Built.** `web/live/scripts/compare-with-command-line.mjs` compares the engine of the editor with the native command line in CI, sample by sample, also after changes while it plays. The quick edits and the mistakes have been tests since step 4.
   Help, its examples, the cookbook and the README say how a sound is written. About 200 lines.

Steps 1 and 2 are first because they need no browser, and the browser uses exactly what they build. What could make step 3 impossible was measured beforehand, but not all of it, as said above.

## Alternatives

- **A whole new engine for each change**, the old one ringing out beside it. This was one of the trials, and the part with the worker and the ring is
  from there. It obeys both rules without any comparing. But `.duck` acts on half of the music during a change, wrong by up to 20 dB, quick edits took
  673 MB, and a limit on engines cuts the thirteenth tail.
- **Graphs as numbers in memory that was set aside**, with the engine in the callback. Nothing is allocated there. But all that a sound can be needs a second form and a
  second reader, and the memory is a limit that an author meets: it refused sounds that the command line plays. It paired sounds by number, so notes
  of other sounds took each other's voices.
- **The engine in the callback, preparing in slices** (T). An edit of a small text is heard after 11 to 27 ms, which nothing else reached. But the callback then allocates, the garbage collector of Firefox stops the music,
  and every sound of the library has to say what each piece of its preparation costs. For writing, 70 ms is soon enough.
- **One worker for everything** (U), with the compiling cut into steps. The least code, and no message. But the thread that has to deliver the sound does all other work too: it needs 100 ms of lead, and each new feature is a new risk
  for the music. That the compiler can already go step by step is worth knowing.
- **Far ahead, and computing again after an edit** (V), from the copied memory of a second engine. An edit is heard soon at any lead. But every block is computed twice, the lead is thrown away at the moment when most is to be done, and the
  build changes what the MoonBit compiler gives out.
- **A change as an object that the engine advances**, one step in each of its turns, as in S. It then has to be kept, dropped and compared while other messages come. A function that is called in between needs none of that, as the change stays one call.
- **A change in one piece.** The simplest, and enough for all texts that we have. But the largest ones would leave 30 ms of the lead, on a slower machine nothing.
- **The past made as it fills**: see "The memory for the past".
- **The engine writes that the callback plays**, at a start, as in S. Then two write the same word, and a pause during the start is lost. **The page writes it when it sees the new run**: then a start waits for a page that may be busy.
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
- One sound of a real text takes longer to make than the lead.
