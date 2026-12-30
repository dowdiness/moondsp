# ADR-0040: Text input is a draft with no history

- **Status:** Accepted
- **Date:** 2026-11-30
- **Related:** issue #296, [ADR-0028](0028-tracked-and-untracked-told-apart-at-the-entry.md),
  [ADR-0030](0030-players-accept-scores.md),
  [ADR-0031](0031-playback-material-is-one-view.md)

## Context

A `PlaybackInput` came in two kinds. A Draft's prepared input carried its
version and source map and compiled *tracked*. `PlaybackInput::text` (the
wire's `kind: "text"`) carried bare text and compiled *untracked*, through a
second parse path: `parse_untracked_source`, without the Draft's 32-level
syntax depth limit, producing `CompiledMaterial::UntrackedPattern` or
`UntrackedSong`, which the player and the browser authoring module matched
beside the tracked variants.

No deployed sender uses text: `web/live` always prepares a Draft. Text is sent
by the local test page `web/index.html`, the scheduler probe, the playback
controller tests, the allocation audit and MoonBit tests. Those are hosts that
keep no Draft, and the wasm player already contains everything a Draft needs.

Removing text input would make every such host load the authoring module to
build a source map the player can build itself. Keeping it untracked keeps a
second compile path and a second material kind for no behaviour a host needs:
voices sound the same, and continuity across updates is keyed by pattern
structure for both kinds (ADR-0031).

## Decision

1. **Text input is prepared as a Draft with no history would prepare it.**
   `PlaybackInput::text(text)` takes a fresh source epoch and the text's
   source map, so its events carry origins local to that text. It raises
   `DraftEditError` only when draft identities run out; problems in the
   source are still reported by `compile`.
2. **No Draft takes a text input's epoch.** Draft epochs count up from 1 and
   text epochs count down from 2^53 - 1, so origins of text the player
   prepared never resolve in a Draft — not in the receiver's instance, and not
   in a sender's that counts from 1, such as the browser's authoring module.
3. **Another instance is given the text.** With `PlaybackInput::identities` it makes
   the input of the sender's Draft, and without them this one (changed 2026-12-30; it
   was a wire with witnesses).
4. **Compiling has one path.** `CompiledMaterial` is `Pattern` or `Song`, both
   tracked. `parse_untracked_source`, the untracked material variants and the
   optional arguments of the player-source parser are removed.
   `PlaybackInput::source()` and `version()`, which nothing read and which
   for text would name a version no sender knows, are removed.
5. **Untracked material remains for content built without source text**, such
   as `PatternDoc::lower()` and `@mini.parse_song`, played through
   `Score::pattern` / `Score::song`.

## Consequences

- Text input gets the Draft's 32-level syntax depth limit; with a player's
  query window both kinds already had the 8192-character limit and admission.
- Text input records onset observations, since its events have origins.
- Continuity across updates does not depend on epochs: it is keyed by pattern
  structure and occurrence identity (ADR-0031, ADR-0033).
- Tests and test pages keep sending text without depending on an untracked
  path.

## Rejected alternatives

- **Remove text input.** Every host without a Draft would need the authoring
  module, and the test page, probe and audit would need it too, to save a few
  lines in the decoder.
- **Keep text untracked and move only the tests.** Keeps the second compile
  path and material kind.
