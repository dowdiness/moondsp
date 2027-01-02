# Compiled size, 2027-01-02

What a large score costs before it is heard, and what its words are for (#912). On WSL2 with 8 cores.

Most of it was measured on `b56d82df`, where the limit was 16,384 words, in a build that had it and its
neighbours four times as high. Since then the limit is 131,072 ([looser limits](2027-01-02-looser-limits.md)),
and the edits near that one were measured on `2a5bb4b5`.

The scores are those of `web/live/scripts/dense-score.mjs`: 16 different bars for each layer, 8 pitched
notes to a bar, each layer with a name.

| Layers | Notes | Words that are limited | Of 131,072 |
|---:|---:|---:|---:|
| 5 | 640 | 14,699 | 11% |
| 11 | 1,408 | 29,477 | 22% |
| 22 | 2,816 | 56,130 | 42% |
| 50 | 6,400 | 122,909 | 93% |

## From an edit to its sound

`measure:playback`, 25 edits for each number, median in ms. The two numbers are rounds 2 and 3.
"Busy" has a worker that never rests for each core.

| | Chromium | Firefox | WebKit |
|---|---:|---:|---:|
| short text | 66, 71 | 85, 56 | 80, 80 |
| 5 layers, with the limit of 16,384 | 91, 87 | 118, 116 | 98, 104 |
| 5 layers | 91, 91 | 112, 119 | 104, 96 |
| 11 layers | 112, 105 | 150, 167 | 120, 120 |
| 22 layers | 137, 133 | 243, 274 | 176, 208 |
| short text, busy | 74, 74 | 85, 83 | 84, 88 |
| 5 layers, busy | 121, 127 | 157, 196 | 148, 152 |
| 11 layers, busy | 173, 176 | 276, 276 | 249, 194 |
| 22 layers, busy | 250, 248 | 433, 405 | 276, 348 |

- Without the busy workers no round of these two missed a block. With them there were three misses in
  36 runs, of a short text, 5 layers and 11 layers, and none with 22. 12 of the 36 are of the build with the
  limit of 16,384, whose busy runs the table leaves out.
- Round 1 is left out. Other programs were building on the machine that evening and probably did then. Its numbers for the same build and text are
  up to three times as high. In it, 22 layers were heard within a second after only 13 of 25 edits in
  Firefox and 14 in WebKit, with 7 misses in Firefox. This is what so large a score may do on a slow or
  crowded machine.

Near the limit of `2a5bb4b5`, one round, and a second in Chromium:

| | Chromium | Firefox | WebKit |
|---|---:|---:|---:|
| 22 layers | 155, 173 | 244 | 208 |
| 50 layers | 247, 300 | 560 | 408 |

- So a score of 6,400 notes is heard a quarter to half a second after an edit, and no block was missed.
- With the busy workers 50 layers were heard within a second after 25 and 19 of 25 edits in Chromium, 15 in
  Firefox and 16 in WebKit. No block was missed in those runs either.
- A second round of 22 layers in Firefox heard 14 of 25 edits in time, as in round 1. The machine was not watched
  while a round ran, so this cannot be told from a slow computer.

## Compiling, and a block

`measure:blocks`, two rounds, the lower of the two: shortest time to compile in ms, and the mean for a
block of 128 frames in µs, of the 2,667 that it has. The rounds differ by up to 6 times, so these say
what the work takes at best, and not what an author meets.

| Layers | Compile: Chromium | Firefox | WebKit | Block at 80 bpm | At 1000 bpm |
|---:|---:|---:|---:|---:|---:|
| 5 | 27 | 28 | 19 | 74, 64, 44 | 102, 90, 60 |
| 11 | 70 | 78 | 47 | 115, 96, 62 | 169, 152, 93 |
| 22 | 133 | 183 | 88 | 166, 128, 93 | 229, 225, 130 |

The time to compile grows a little faster than the size. Taking a compiled score took 0.7 to 4.4 ms at best.

## What the words are for

5 layers, 640 notes, 23 words for each:

| | Words | Share |
|---|---:|---:|
| a note: 4 for the node, 1 for the sound, 2 each for the pitch and its place in the text | 5,760 | 39% |
| the table that ranks what members play, by which an edited score is matched | 3,134 | 21% |
| the steps of a bar and their weights | 2,880 | 20% |
| all else: frames, controls, sounds, routes | 2,925 | 20% |

- **A score without names is larger.** The address by which a member of an edited score is found again
  spells out all that it plays, down to the next name. 5 layers take 14,699 words
  with names, and 22,534 written in place.
- Nodes that are equal but for their place in the text are 52% of the words here, and 26% in
  `light-orbit`. Equal with their place, they are 3% and 0%. So sharing them needs a place for each note
  outside the nodes, whose words are not taken off these 52%. This was counted, not built.

## What follows

- The size no longer refuses music that an author writes: 50 layers of 16 bars fit.
- What a large score costs is the wait after an edit, and not the block. So fewer words, or less to do for
  each, would be felt before a higher limit would.

Not measured: memory in the browsers, other machines, and a text made to be slow at this size.
