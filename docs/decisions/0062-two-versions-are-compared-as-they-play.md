# ADR-0062: Two versions of a score are compared as they play

- **Status:** Accepted
- **Date:** 2026-12-30
- **Related:** issue #810,
  [ADR-0051](0051-layers-are-measured-from-one-performance.md),
  [ADR-0054](0054-one-report-to-read.md),
  [ADR-0057](0057-one-command-plays-a-score.md),
  [ADR-0060](0060-a-range-is-measured-in-the-whole-score.md)

## Context

An author who cannot listen changes a score and wants to know what the change did to the
sound. ADR-0054 left that to `diff` between two reports. It is not enough: a report has
levels, brightness and notes per second, and a changed melody or a longer echo often leaves
all of them as they were. A change of tempo or an added part changes nearly every row.

Six forms were tried on 19 pairs of scores: tables of differences, each edit played alone, a
diff of the text with its effects, the finished sounds alone, versions side by side, and the
notes in sentences. Tables printed nothing for a changed melody, for 0.4 dB of gain and for
another echo. No single measure caught every change, so this takes the best one for each.

## Decision

1. **`--compare old.mini` says what changed, below the report of the new version.** The
   report itself stays the same. The author names both versions, and the command remembers
   nothing. Files that `-o` writes hold the new version.
2. **Both are played side by side, a block at a time.** Where a part starts and ends at the
   same frames in both, the sounds are subtracted, layer by layer. Nothing is stored for it. A
   part that has moved starts at another fraction of a frame, so there only levels, brightness,
   sends and notes are compared. Parts are the same by their name. What one version has alone is
   told with its level and layers, and a layer is compared only over the parts that both have. A
   song is not compared with a pattern, which has no parts.
3. **What differs is measured apart from the level.** It is the energy left in the new sound
   without what the old one gives at the level that fits best. So a change that levels do not
   show is not lost, and a change of gain is not told twice.
4. **An edited layer is always told, even when its own sound is the same.** One that is not
   edited is told from 0.5 dB, 5% of brightness, 0.05 of a send or another difference that is
   less than 20 dB below it, such as a bass that is ducked less. What sounds outside every `let`
   is told like an edited layer, since its code is not known. How loud it is beside the mix is given too, since 6 dB of a layer 29 dB below
   the mix is hardly heard. All others are named once.
5. **A `let` is what its name says.** Of the other layers, the same code is the same layer
   wherever it is. The rest keep their order, and are paired by how much of their code is
   alike, if it is more than half. A `let` that only has a new name does not count as an edit
   where it is used.
6. **The old version is played at the tempo of the new one, and a pattern for as many
   cycles.** So a new tempo does not hide the other changes. This is said, and also when
   the old pattern has more cycles than are compared.
7. **Both use the `samples.json` beside the new version.** The old one often comes from `git
   show`, through a pipe or a temporary file, where no samples are.
8. **`--cycles` compares the same cycles of both.** It is refused when they hold other parts,
   or other cycles of a part, unless both hold the whole part.
9. **"The same" is only said of what was compared.** The whole is the same when no part moved,
   came or went, and what differs is no more than rounding, 130 dB lower, in each part, between the
   parts and after the end. A layer is the same when that is so wherever it is heard. When it is
   also heard where a part came, went or moved, the text says that it is so as far as that can be
   compared. When a pattern goes on in another way after what is played, it says "in these cycles".
10. **A spectrum starts anew where a part starts or ends.** So a part is as bright wherever it
   is, and one threshold does for all. The report measures the brightness and the sends of a
   layer in the parts that use it, as it does the level.

## Consequences

- The run takes twice as long, 10.2 instead of 4.9 seconds for `examples/kalimba-garden.mini`.
  `--cycles` shortens it.
- A layer is compared before effects, room, delay and master, as in the report. When no layer
  differs and the mix does, the text says that the change comes after them.
- An edit of a `sound`, of `master` or of how a section uses a layer has no line of its own. Its
  effect on the layers and the mix is told.
- A line that is taken out while a similar one is added is told as edited. The text shows what
  it was.
- Changes within a note, such as a filter that moves another way, are told as what differs,
  without a name for them. When the notes changed too, only those are told.
- `mini` gives the code of a layer, and a player's cue can take another tempo.

## Rejected alternatives

- **Play each edit alone.** The author can do this with a version in between.
- **Compare only the finished sounds.** It cannot say which line did it, and what is said
  about hearing was never checked by listening.
- **More than two versions side by side.** Small differences split every row.
- **Match layers by their place.** It found 630 of 1105 edited lines in made-up edits, and the
  likeness of their code found all, with 9 false pairs.
- **Refuse when the tempo differs.** Then a common edit could not be compared at all.
