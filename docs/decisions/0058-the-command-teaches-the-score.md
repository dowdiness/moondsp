# ADR-0058: The command teaches how a score is written

- **Status:** Accepted
- **Date:** 2026-12-29
- **Related:** issues #697, #737 and #818,
  [ADR-0054](0054-one-report-to-read.md),
  [ADR-0057](0057-one-command-plays-a-score.md)

## Context

An author with only the command, a person or an agent, could not find out what a
score can say. The help listed the sounds and gave an address for the rest. An
unknown method was refused by name alone, so whoever wrote `.reverb` had to know
that it is `.room`. Choosing `.begin` and `.end` for a recording took guesses,
since nothing said where it is loud.

Three prototypes of different shapes were tried on writing tasks before this was
chosen.

## Decision

1. **`moondsp` without a score lists all that a score can say.** The list is made
   from the vocabulary that the parser reads and that completion in Live shows.
   The tables of `docs/mini-notation.md`, which are the help in Live, are filled in
   from it too, and a check fails when they differ.
   A call cannot be added without a description and an example, and a
   test has a player accept every example.
2. **A refusal shows how the call is written.** Where the author has named a call
   and uses it wrongly, it is that call. For an unknown name, it is up to four that
   the author may mean. When none is near, it is every name that can stand there.
3. **One rule finds what is near, for calls and sounds.** The first of these that
   finds any: the name in another case, a word of a name or of its description, a
   typo. The words of musicians are in the descriptions, where people read them.
   There is no hidden table of synonyms.
4. **The help and the report measure recordings by the same formula.** The loud
   part is from the first to the last 10 ms that are within 20 dB of the loudest
   10 ms. It is given as the fractions that `.begin` and `.end` take. The peak says
   how loud "loud" is.
5. **A value that no voice can play is refused**, also for `.pan` and `.gain`. They
   gave a warning, and then the note was missing or the render failed. A gain above
   1 can be played and stays a warning.
6. **Built-in sounds are not made equally loud.** That would change every score
   that exists, and `.gain` does it where it matters.

## Consequences

- `mini` says what is right as data (`Answer`), and only the command turns it into
  lines. Live shows the message alone, as before.
- Rewriting a description can lose a word that authors look for. A test holds some
  twenty words, among them ones that must find nothing.
- The marks inside quotes are listed by hand beside their parser. A test reads each
  one, but a new mark can be forgotten.
- The help decodes every recording. For the built-in ones that takes about 0.2
  seconds. A long recording of the author's at another rate adds about half a
  second.

## Rejected alternatives

- **Topics to ask for, such as `moondsp help room`.** Whoever does not know the name
  cannot ask, and a refusal already shows what is near.
- **Examples in the list.** It would be twice as long, and the example is needed
  only when a call goes wrong.
- **Recommending a value for `.end`.** What suits a short note played backwards
  depends on the length of the note, not only on the recording.
- **An average level for each recording.** It depends on how long the quiet end is,
  so two of them cannot be compared.
