# ADR-0064: A score has its recordings with it

- **Status:** Accepted
- **Date:** 2026-12-31
- **Related:** issue #825, [ADR-0045](0045-project-samples.md), [ADR-0026](0026-sample-playback.md)

## Context

To hear one recording of their own, users of the library declared a name, chose the limits of a store, decoded the file,
registered it in the slot of the name, and made a context and a player. It took about 25 lines. A name could stay without
its sound, and the drums and the built-in recordings were missing.

## Decision

1. **A catalog can have the file of a sample.** `catalog.add_recording(name, bytes, root=)` gives both at once. A song keeps the
   catalog that it was read with, so `@render.audio(song)` needs nothing more.
2. **A sample says where its waveform comes from:** it is generated, bundled with the library, a file, or external. The
   host brings an external one, as the command line does, which reads only what a score plays, and the page, whose worklet
   gets the values later.
3. **The catalog has the bytes of the file, not its values.** The rate is known only to a player, which decodes a file when a score
   that plays it starts.
4. **A player with a loader learns its samples from the scores that it compiles.** It refuses a score that has another sample
   in a slot that is taken. A player with a catalog of its host learns nothing.
5. **The store of `@render` grows as it loads.** It starts empty, and `make_room` gives it larger memory between two blocks. Voices
   read the memory anew in each block, so those that sound go on. In the page the store keeps its fixed size, as
   it would grow on the audio thread.
6. **`Cue::start_at` knows its song.** A cue that came as words has none, and plays from the beginning up to there.
   That sounds the same and takes longer.

## Alternatives considered

Each was built, with the same six programs as tests.

- **The player asks a function for a recording by its name.** A name is written twice, once for the catalog and once in the function.
  Neither the command line, which reads files asynchronously, nor the page could use it.
- **One object has the catalog, the store and the player.** Recording with it ends what it plays, and the two hosts cannot use it.
- **`audio(song, samples=)`.** What a song was read with has to be passed a second time, and can be another one.
- **A fixed store of 32 MiB**, as the page has. Each `audio` with a recording of 0.1 seconds would take it.

## Consequences

- A player keeps the slots of every score that it compiled, also of one that never played. There are 64.
- A player that has a recording cannot take another file with its name.
- `@sample_files.load` reads all files of a manifest.
