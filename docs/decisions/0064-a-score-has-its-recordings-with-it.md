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
4. **A player knows a recording by itself, not by its number.** The number of a sample is its place in one catalog. A player
   that loads its samples remembers the sample in each entry of its store, and gives a cue the entry for each number when the
   cue starts or replaces another. So scores need no common catalog. Each note takes its entry when it is read.
5. **The loader only returns a waveform.** The player finds room for it, writes it, and frees what neither the score that plays nor
   the next one needs. What was in use at the same frame stays, as one of its notes can wait for the next block.
6. **The page writes to the store itself**, while the score plays. There a player gets the catalog of its host, an entry has the
   number of its sample, and a note without its waveform is silent.
7. **The store grows as a player loads.** It starts empty, and `make_room` gives it larger memory between two blocks. Voices
   read the memory anew in each block, so those that sound go on. In the page the store keeps its fixed size, as
   it would grow on the audio thread.
8. **`Cue::start_at` knows its song.** A cue that came as words has none, so it has no `start_at`.

## Alternatives considered

The first two were built, with the same six programs as tests. Both had the fixed store.

- **The player asks a function for a recording by its name.** A name is written twice, once for the catalog and once in the function.
  Neither the command line, which reads files asynchronously, nor the page could use it.
- **One object has the catalog, the store and the player.** Recording with it ends what it plays, and the two hosts cannot use it.
- **`audio(song, samples=)`.** What a song was read with has to be passed a second time, and can be another one.
- **A fixed store of 32 MiB**, as the page has. Each `audio` with a recording of 0.1 seconds would take it.
- **A player learns the numbers of the scores that it compiles.** This was built too. It refused another file with a name that it
  had, the same files in another order, and the 65th sample, also if the others were never played.

## Consequences

- A score that is played again after others can have to load its samples again.
- The command line has no limit for all samples together any more. One is at most 30 seconds long, as in the page.
- `@sample_files.load` reads all files of a manifest.
