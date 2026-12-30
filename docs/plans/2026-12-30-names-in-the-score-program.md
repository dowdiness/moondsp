# Names in the score program

- **Status:** Accepted and built, 2026-12-30
- **Date:** 2026-12-30
- **Scope:** `internal/score_program`, `internal/clock_grid`, and the code in `mini`,
  `song`, `internal/compiled_score`, `scheduler`, `voice`, `palette` and `sound_bank` that uses the
  same words. Sound, timing and the numbers of a compiled score do not change.

## Rules

1. **One thing has one name**, in every package. `CONTEXT.md` comes first where it has a word.
2. **A name says what the thing means for the music**, not where it is stored.
3. **A question has the name of a question.** `step.effect(image) is Some(_)`, not `place_of(op) >= 0`.
4. **"None" is `None`.** `Int32?` and `Node?` as results allocate nothing on wasm-gc and native
   (checked in the generated code with moon 0.1.20261218). An `Int64` inside does allocate, so
   ticks keep their named constants.
5. **A type carries the numbers, so its methods can have short names.** `node.step_count(image)`, not
   `image[node + 1]`.

## 1. The compiled score as numbers

| Now | New | Why |
|---|---|---|
| `image`, `words`, `w`, `a`, `b : FixedArray[Int32]` | `image : ScoreImage` | One thing with five names. Of `core`. The compiler reads one through `ScoreTables`, see below |
| `node`, `op`, `p`, `root : Int32` | `node : Node` (`struct Node(Int32)`) | An operation of the score |
| `TAG_*`, and `15`, `17`, `20`, `26` written out | `enum Operation`, `node.operation(image)` | The compiler then names every `match` that forgets one |
| `image[node + 1]` | `node.child_count(image)` | |
| `image[node + 4 + i]` | `node.child(image, i)` | |
| `image[node + 2]` of a Euclid | `node.step_count(image)` | Also for `Sequence` and `Weighted` |
| `image[ends + i - 1]`, `image[ends + i]`, `w[p + 3 + 2 * n]` | `node.step_ends(image)`, then `ends.start(image, i)` and `ends.end(image, i)` | The end of the last step is the length of all. It was computed in two ways |
| `image[14]`, `image[15]`, `image[16]` | `image.kind()`, `image.body()`, `image.source_epoch()` | |
| `image[0]`, `image[1]` | `image.milli_bpm()`, `image.highest_milli_bpm()` | In thousandths of a beat per minute |
| `Program.prefix` | `Program.playable_words` | The words after them are only compared |
| `Program.looped` | `program.is_pattern` | A song can repeat too |
| `score_i64(w, at)` | `image.long(at)` | |
| `OVERLAY` (12) | `TAG_STACK` | The same number for the same thing |

## 2. Time

| Now | New | Why |
|---|---|---|
| `Position.c` | `Position.cycle` | |
| `Position::cycle(before)`, `phase(before)` | `cycle_at(side)`, `phase_at(side)` | |
| `before : Bool` | `side : BoundarySide` (`Before`, `After`) | At a boundary, which side of it is meant |
| `x.mixed(t.c, t.num, t.den)` (at least 41 calls) | `x.copy_from(t)` | That is what it does |
| `x.mixed(cycle, num, den)` | `x.set_cycle(cycle, num, den)` | |
| `x.set(num, den)` | `x.set_fraction(num, den)` | |
| `from_cycle … to_den`, `span_lo_*`, `span_hi_*` | `Window` with `from`, `from_side`, `until`, `until_side` | Prepared for each depth |
| `is_point`, `point` | `window.set_moment(position)` | A window whose two sides are the same needs no flag |
| `retime`, `reflect_time` | `change_rate`, `mirror` | |
| `lap`, `repetition()` | `lap`, `lap_at()` | |
| `BUS_MAX`, `clock_grid.MAX_TIME`, `MAX` in `position.mbt` | `MAX_TIME` | One number, defined three times |
| `SCORE_GROWTH` | `FINEST_GRID` | The limit of how finely a score divides a cycle |

## 3. What a query finds

| Now | New | Why |
|---|---|---|
| `ScoreRow`, `rows`, `row` | `FoundNote`, `notes`, `note` | A slice or a voice is looked up through the same type, so its comment stays |
| `ScoreRow.start`, `finish` | `starts`, `ends` | Of the whole note |
| `ScoreRow.lo`, `hi` | `seen_from`, `seen_until` | The part of it that the query covers |
| `ScoreRow.atom` | `written_as` | The node of the note |
| `ScoreRow.voice` | `played_by` | The node that gives it another sound, or none |
| `ScoreRow.refs`, `count` | `references`, `reference_count` | |
| `ScoreQuery.used` | `note_count` | |
| `ScoreQuery.calls`, `passes`, `emitted`, `deepest` | `node_visits`, `note_visits`, `notes_made`, `deepest_visit` | Work that the cost is compared with |
| `ScoreQuery::visit` | `find_notes`, and one function for each operation | 497 lines today |
| `query_scaled`, `query_reversed`, `query_scrambled` | `find_at_rate`, `find_mirrored`, `find_scrambled` | |
| `choice` | `layer` | Which layer of a stack is asked for |
| `begin_window`, `next_entry`, `query_entry` | `begin_block`, `next_member`, `find_member_notes` | |

## 4. Controls and routes

| Now | New | Why |
|---|---|---|
| `route`, `link`, `route_link` | `route : Route`, `step : RouteStep` | What applies to a note, from the inside out |
| `image[link]`, `[link + 1]`, `[link + 2]` | `step.outward()`, `step.control()`, `step.clock()` | |
| `-route` | `route.innermost()` | The sign is how it is stored |
| `clock_link`, `map_clock` | `clock : ClockStep`, `enter_clock` | `transport.Clock` is something else |
| `op_key_for_instrument(…) < 0` | `control.key_for(instrument) is None` | |
| `walk_route`, `WalkMode` | `read_route`, `RouteReading` | |
| `resolve_walk_slot` | `slot_to_write` | |
| `BusReader`, `bus` | `ControlReader`, `reader` | A bus carries sound everywhere else |
| `BusReader::provider` | `value_of` | |
| `eval_control_op` | `read_control` | |
| `once`, `speed`, `span` | `is_one_shot`, `age_rate_num`, `age_rate_den` | |
| `keys_lo`, `keys_hi`, `mask_lo`, `mask_hi`, `candidate_lo`, `candidate_hi`, `active_lo`, `active_hi` | `ControlSet`, made once, with `contains`, `add`, `remove`, `clear` | The two words are handled by hand in six places. In one of them the second was wrong (`0e66713b`) |
| `plan_follows`, `bind_follower` | `Follower::choose_controls`, `Follower::follow_note` | |
| `Follower.work`, `route_work` | `read_cost` | |
| `BusPlan`: `NoBuses`, `Bind`, `Mapped`, `Gated`, `Placed` | `RoutePlan`: `Plain`, `Controlled`, `Retimed`, `Alternating`, `ThroughEffect` | |

## 5. Effects after a phrase

`CONTEXT.md` says **written effect**. The code says "place".

| Now | New | Why |
|---|---|---|
| `compiled_score.Place`, `Places` | `WrittenEffect`, `WrittenEffects` | The word of the glossary |
| `mini.WrittenPlace`, `PlaceTable`, `PlaceCall` | `EffectUse`, `EffectTable`, `EffectCall` | |
| `scheduler.PlaceSpec`, `PlaceSpecs` | `PlayableEffect`, `PlayableEffects` | A written effect with its patch, ready to be played. The score beside it is a `PlayableScore` |
| `scheduler.ExecutableScore`, its `prepare` | `PlayableScore`, `exchange` | A score that its scheduler can play. `exchange` returns an `Exchange` |
| `scheduler.PlaceValue` | `ChangingInput` | An input whose value is not one number |
| `scheduler.Place` | `Effect` | It sounds and has the past. `palette.Effect` is not used in this package |
| `voice.PlaceInput` | `EffectFeed` | `palette.EffectInput` is something else |
| `PlaceReader`, `place_value`, `place_work` | `EffectReader`, `setting`, `read_cost` | |
| `way`, `ways`, `find_way`, `way_sets` | `mark`, `marks`, `sounding_mark`, `mark_sets` | Its comments say "mark" already |
| `into : Int32`, −1 for the mix | `plays_into : Int32?` | A compiled score as words still has −1 |
| `place_of(op) >= 0`, `encode_place` | `step.effect(image) is Some(_)`, `effect_word(number)` | |
| `hums` | `sounds_by_itself` | |
| `is_called`, `is_told`, `look` | `was_held`, `has_settings`, `update_sleep` | `was_held` and not `was_fed`: a section that plays holds an effect without feeding it |
| `level`, `notice` | `fade_position`, `samples_left` | Both count samples |
| `Ago::aim`, `aims` | `set_times`, `sets_times` | |

## 6. Songs

| Now | New | Why |
|---|---|---|
| `occurrence`, `placement`, `i` | `part : Int32` for its number, `PartRow` for where it is written | Mini writes `part_id`; `song.SongPart` has the word |
| `section` | `section` | What a part plays. Several parts can play one |
| `OccurrenceRow`, `occurrence_count` | `PartRow`, `part_count` | |
| `Material`, `Cursor` | `PartContent`, `PartCursor` | |

## 7. The cost

| Now | New | Why |
|---|---|---|
| `CostWitness` | `CostAnalyzer` | Its own comment calls it so |
| `query_node`, `provider` | `cost_of_notes`, `cost_of_value`, and one function for each operation | |
| `follower_maxima`, `follower_maximum` | `most_follower_reads` | |
| `ClockPath` | `TimeBounds` | How fine and how large times can get below a node |
| `ClockPath.growth`, `offset` | `finest_division`, `farthest_cycle` | |
| `contained` | `is_in_one_cycle` of a `Question` | |
| `13 + pool`, `prefix + 10` | `most_follower_reads(program, pool)`, `onset_reads(program)` | |

## 8. Elsewhere

| Now | New |
|---|---|
| `is_of_text : Bool`, `add_instrument_inner` | `origin : SoundOrigin` (`Text`, `Host`), one function |
| `draft_span_key`, `draft_map_untouched`, `draft_apply_edits` and 6 more in `mini/draft.mbt` | `span.key`, `span.moved_token`, `apply_edits`: methods, or the name without the prefix |
| `max_i32(a, b)` | `a.max(b)` |
| Words of a score read by index in `core` | Methods of `ScoreImage`, `Node`, `Route` and `PartRow` |

## What stays

- `iter2`: MoonBit's `for key, value in …` asks for this name.
- `gcd`, `num`, `den`, `i`, and `lo`, `hi`, `mid` inside a binary search: known words in a few lines.
- `ply`, `iter`, `euclid`, `jux`, `degrade`: words of Mini.
- `ScoreCost`, `Amount`, `share`, `Cue`, `Selection`: they say what they are.
- Names on the wire, in JSON, in Mini and in the language of sounds.

## How MoonBit is used for it

Tried with the 27 operations of a score, on wasm-gc, native and js. Times are those of a walk that does
almost nothing else, so they are the worst case, from one run each.

| Feature | Result | Use |
|---|---|---|
| Enum without payload, looked up in a table by its number | No allocation. +9 % on wasm-gc, −28 % on native, +4 % on js | **Yes**, `Operation`. A forgotten operation is an error of the compiler |
| The same, by a `match` from number to enum | +33 % on wasm-gc | No, the table |
| Enum with payload, `Fast(child~, rate~)`, read and matched at once | Allocates at each read. `#inline` does not help at this size | Not where a score is played |
| `struct Node(Int32)` with methods | No allocation | **Yes**. The layout is then written in `layout.mbt` only |
| `Int32?` and `Node?` as a result | No allocation | **Yes**, in place of −1 |
| Array pattern, `[_, _, _, _, child, seed, ..]` | No allocation, as fast as indexing or faster | Only for what one function reads. In several readers it would repeat the layout |
| A function that takes a closure, `each_child` | Allocates, 3 to 9 times as slow | Only when compiling |
| A trait resolved by the compiler in place of `WalkMode` | Not faster, slower on native | No |
| `#valtype` with several fields, for a time or a window | Allocates on wasm-gc | No |
| Methods | Only a package that imports the one that defines a type can call them, read its fields or match it. `build` and `read` pass on types of `core`, and packages above may not import `core` | **Yes** inside `internal/score_program`. `build` and `read` still list functions for the packages above |
| Cascade, `time..copy_from(moment)..subtract(start)` | Only syntax | **Yes**, where one position changes in steps |
| `moon ide rename --apply` | Changes a name by its meaning in all packages, but not in comments | **Yes**, one commit for each group of names |

`"%identity"` turns a number into an enum without a table. It is meant for the core library and does not check the
number, so it is not used.

## What the packages above see

`song` and `mini` write the words of a score, so they need the numbers of operations, `TAG_*`. Those stand once, in
`core/node.mbt`, and `Operation` takes them from there. What `song` reads back after writing goes through
`build.ScoreTables`, which is defined in `build`, so that it has methods for them.

A package with the layout that all of them import would give `song` the types `ScoreImage` and `Node` too. It would
change the rule of `scripts/check-architecture-boundaries.sh` about who may import what, so it is not part of this.

## What was measured

Playing a score is as fast as before or faster, and allocates nothing:
[the record](../performance/2026-12-30-names-in-the-score-program.md). A window of two positions for each depth was slower in
a small trial, but not in the query.

## Breaking

These public names change: `Catalog::add_instrument(is_of_text?)`, `EffectPatch::hums`,
`Ago::aim`, `PlaceSpec`, `PlaceSpecs`, `PlaceValue`, `no_places`, `PatternScheduler::places_sound`,
`PlaceInput`. No old names are kept.
