# Architecture decision records

A record holds one decision that is hard to go back on or that others build on, with the
facts it rested on. It lets a reader see why, and notice when a fact no longer holds.

Most decisions need no record. What a sound or a method means is in the guides, what a
package may import is in the scripts that check it, and the reason for a piece of code is
a comment beside it.

## In force

- [0067: Sounding voices read their controls as functions of time](0067-voices-read-controls-as-functions-of-time.md)
- [0068: Audio is calculated in Float](0068-audio-is-calculated-in-float.md)
- [0069: The phase of an oscillator is an integer](0069-the-phase-of-an-oscillator-is-an-integer.md)
- [0070: Layers are measured in the performance of the whole score](0070-layers-are-measured-in-the-whole-performance.md)
- [0071: A loop file is a pass of a score that already plays](0071-a-loop-file-is-a-pass-of-a-playing-score.md)
- [0072: The live editor renders ahead in a worker](0072-the-live-editor-renders-ahead-in-a-worker.md)

## Replaced

None yet.

## Writing one

One decision on one page, that can be read in two minutes:

| Section | What it says |
|---|---|
| In short | The decision, and what it is easily mistaken for |
| Background | The facts at that time, with numbers only if the decision rests on them |
| Decision | What is done, one point a line |
| Rejected | What else was considered, and why not |
| Impact | What follows, good and bad |
| Open | What is not solved, and what nobody has checked |

- Write only what a measurement, the code or a record shows. Call the rest "Unconfirmed".
- How it is built, progress and long measurements are elsewhere. Link to them.
- The decision of an accepted record is not changed. Another decision gets a new record, and the
  old one says by which it was replaced.
- Before accepting a new record, read those in force. If it changes a fact that one of them
  rests on, say so in the new record and decide about the old one too.

The records 0001 to 0066 were removed on 2027-01-01. Six decisions of them are written again
here, each with the date when it was made. Older documents and commits still name the old
records by number, and they can be read [as they were](https://github.com/dowdiness/moondsp/tree/9501c5d1/docs/decisions).
