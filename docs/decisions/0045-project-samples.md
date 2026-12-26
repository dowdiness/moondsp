# ADR-0045: Resolve samples in a project catalog

2026-12-12 · [#539](https://github.com/dowdiness/moondsp/issues/539) · Refines [ADR-0026](0026-sample-playback.md).
The types of a sound and their lookup are superseded by
[ADR-0050](0050-every-sound-has-a-root-pitch.md). A sample can take the name of a
built-in sound since
[ADR-0055](0055-built-in-instruments-are-written-in-the-notation.md).

At `2e90d6c0`, `--samples` with only `upright_a4.flac` failed on missing
`piano_c2`. Separately, `check` rejected `breath` before accessing any audio.
The first is a complete replacement contract. The second came from treating
the factory list as the whole Mini vocabulary. Keep both errors in the absence
of an explicit addition. Never infer identity or tuning from a filename.

## The catalog gives the parser its vocabulary

An enum with a local case splits the same facts across factory matches and
project records. A second hierarchy of runtime sounds would duplicate the
playback path. Instead only a `Catalog` issues sounds. A single table supplies
factory names, roots, descriptions and waveforms; position determines the slot.
A new name cannot repeat one in the catalog. A root is a fractional MIDI pitch in
0–127. Mini owns the spelling of notes.

`Catalog::standard()` is the starting
point for both hosts and the default for standalone Mini calls. Lookup uses
only the supplied snapshot, never a second search in the standard catalog.
`catalog.samples()` is a read-only view. An authoring
append copies at most 63 references. The worklet instead reserves slots and
prefix views once per store. Only unpublished slots can change. Both paths
use the same name, pitch, duplicate and capacity rules. Player takes a
`CatalogReader` and reads a `Catalog` snapshot at admission. A fixed catalog
returns itself. For Live, the store's `CatalogBuffer` alone advances the
published prefix on commit. Player has no second layout to synchronize.

Pass an immutable snapshot to Mini, including Draft, playback decoding,
notation projection and completion. The host owns the corresponding store.
Append declarations without renumbering or deleting them for that lifetime.
Compile text again on reopening: order can change slot numbers but cannot
change which waveform a name selects. At cue admission, the player's layout
must extend the Mini score's layout. A different name or tuning at the same
slot is an error, even if the score never triggers it. Compare at most 64
entries once, outside rendering. Hand-built patterns and songs remain the
caller's responsibility, as for query work in ADR-0030. A different root
needs another name or a fresh session.
This keeps the single sampler pool, control paths and release semantics.

`Draft::extend_catalog` applies a nonempty addition as one revision of the
same document. A newly known name can reveal more atoms in a damaged literal,
so Draft recognizes the text again and advances its source map with no text
edits. Unchanged origins remain eligible for [highlighting](0018-playback-visualization-origin-truth.md)
even if the draft still has errors. Draft retains its player query window.
Rejected batches, empty additions and PCM replacements leave the version
unchanged. Previously prepared inputs keep their own catalog and source map.

## Hosts own files and choose when to install audio

`ProjectSamples.register` commits the batch to Draft and retains the slots
and pitches returned by MoonBit. With a graph attached it sends the complete
layout followed by new PCM before notifying editor views. Sending declarations one
at a time could leave a prefix installed after a port failure. The worklet
checks the published prefix and stages the suffix before changing the visible
length. If the send fails, Live closes that graph and keeps the declarations
and prepared audio for the next Play. A failed PCM replacement alone does
not invalidate the layout. See the [worklet contract](../browser-api-contract.md#worklet-lifecycle-and-threading)
and [allocation measurements](../performance/2026-12-13-sample-layout.md).

Use a [manifest](../../examples/local-samples/samples.json) alongside the
score and recordings. Each manifest is a regular UTF-8 JSON file of at most
1 MiB. Both hosts pass the original bytes to the same strict decoder and
the original root spelling to Mini before trimming for display. The limit
applies to a file, not a project. Live writes the compact UTF-8 bytes that
`internal/sample_assets` checked against the same path and byte limits.
Combining valid imports may exceed 1 MiB. In that case Live keeps the
project intact and explains why it cannot download a single manifest.
`--sample-bank` adds one or more lists in argument
order. Resolve relative paths beside each manifest. `check` reads metadata;
`render` opens every recording, including unused declarations, and fails on
missing or bad audio. `--samples` or `MOONDSP_SAMPLES` still replaces all
nine factory recordings. No directory scan or implicit factory fallback.

Live imports metadata without fetching paths. Reconnect the original files
explicitly rather than storing recordings in browser storage or share links.
Export uses the selected basename, so keep reconnected files beside the JSON.
Live asks before exporting repeated paths: they must refer to the same audio
in the CLI. Rename distinct files and reconnect them before exporting.
Choosing another file cancels pending preparation. An unknown name fails
compilation; a known name with no committed waveform is silent. Replacement
keeps the old PCM until commit and playing voices retain it through release.
Remove declarations by reopening with a reduced manifest. A missing name
then fails compilation again.

The Live project owns the file association and current buffer for each
local name. The picker reads that collection for rows and export. Mini compares
replacement roots by pitch, so `69` can reconnect `A4` without changing its
saved spelling. A local preview always reads that project's current buffer;
only a factory preview can request a packaged FLAC. Transfers belong to the
graph. On disposal, installed recordings become prepared again and the graph
drops its queue. No recording retains a UI callback. Both factory and local
PCM transfers use resolved slots. Only the layout, status and receipts need
names. Reopening a manifest resolves slots again.

`internal/sample_assets` owns manifest decoding (including duplicate JSON
keys), declaration from Mini spellings and offline WAV/FLAC preparation.
The CLI resolves one file or embedded source per recording before rendering.
It uses the player's catalog for checking. The Live worker uses the same
conversion. The worklet imports `sounds` without importing any codecs.
Replace `load_bank` with `load_generated` followed by `Recording.register`
for each prepared asset. Embedded hosts can pass owned PCM directly to
`Recording::from_mono` or `Recording::from_stereo`. As amended by
[ADR-0046](0046-stereo-samples.md), only an explicit `"channels":"mono"`
uses the channel mean. There is no trimming or gain normalization.
Equal rates bypass resampling. A 32-radius Blackman-windowed sinc widens on
decimation to attenuate aliases without a platform-specific dependency.

## Limits include old waveforms

Names match `[A-Za-z_][A-Za-z_0-9]*` (64 characters maximum), excluding
drums, instruments, factory names and duplicates. Use one Mini root pitch
in MIDI range 0–127. The 64 entries include 11 factory sounds. Each file is
at most 32 MiB, with at most 8,388,608 decoded channel values and as many
converted channel values before store admission. The store allows 1,440,000
frames per waveform and 8,388,608 floats total (32 MiB), including pending
and retired PCM. A replacement needs contiguous space beside the old wave.
`internal/sample_bank` supplies the default store limits to both hosts without
adding a codec dependency to playback. Live's build decodes the factory FLACs
and combines their durations and widths with the generated waveform definitions. The
page budgets those scalars at the output rate (2,342,400 at 48 kHz) and the
largest candidate for each local name. The store makes the final decision.

A total alone cannot prevent fragmentation. Before local transfers, Live
reserves each factory recording's contiguous block in the same store using
the same rounded-up frame counts. This keeps exchanges independent of download
order without delaying them until the network finishes. `SampleStore::reserve`
does not publish a waveform. An abandoned write or download failure retains
the reservation until retry or graph disposal. The first commit publishes
only the actual frames; a longer waveform than reserved fails with `Length`.
Subsequent exchanges use normal free blocks and may still fail with `Memory`.

After an output-rate change, old previews
count against the page's 8,388,608-scalar selection limit, not against the
new store. Reconnect these files to convert them again. Worker scratch, page buffers and queued
transfers are outside that arena. Per name, the page keeps the current
recording, one in-flight transfer and only the newest waiting replacement.
Before the graph exists, prepared files can be previewed and exported.
Once it exists, only a successful commit receipt promotes a replacement.
See [measurements](../performance/2026-12-12-project-samples.md).
