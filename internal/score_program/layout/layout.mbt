///|
/// A compiled score, as one row of numbers. First its header, then the nodes of its
/// patterns with their routes, then either the members of one pattern or the sections and
/// parts of a song. `ScoreWriter` of `song` writes them. This file says how they are read.
pub(all) struct ScoreImage(FixedArray[Int32])

///|
/// Two words, the low one first.
#inline
pub fn ScoreImage::long(self : ScoreImage, at : Int32) -> Int64 {
  (self.0[at + 1].to_int64() << 32) | (self.0[at].to_int64() & 0xffffffffL)
}

///|
#inline
pub fn ScoreImage::double(self : ScoreImage, at : Int32) -> Double {
  self.long(at).reinterpret_as_double()
}

///|
#alias("_[_]")
#inline
pub fn ScoreImage::get(self : ScoreImage, at : Int32) -> Int32 {
  self.0[at]
}

///|
pub(all) enum ScoreKind {
  /// One pattern, which goes round until it is stopped.
  Pattern
  /// Parts, and then an end.
  Song
  /// Parts, and then the first one again.
  RepeatingSong
}

///|
const HEADER_TEMPO : Int32 = 0

///|
pub const HEADER_HIGHEST_TEMPO : Int32 = 1

///|
const HEADER_SETTINGS : Int32 = 2

///|
pub const HEADER_KIND : Int32 = 14

///|
pub const HEADER_BODY : Int32 = 15

///|
const HEADER_SOURCE_EPOCH : Int32 = 16

///|
pub const KIND_PATTERN : Int32 = 0

///|
pub const KIND_SONG : Int32 = 1

///|
pub const KIND_REPEATING_SONG : Int32 = 2

///|
pub fn ScoreImage::kind(self : ScoreImage) -> ScoreKind {
  match self[HEADER_KIND] {
    KIND_PATTERN => Pattern
    KIND_SONG => Song
    KIND_REPEATING_SONG => RepeatingSong
    _ => abort("not a kind of score")
  }
}

///|
pub fn ScoreImage::milli_bpm(self : ScoreImage) -> Int32 {
  self[HEADER_TEMPO]
}

///|
/// The fastest tempo, in the same unit, at which a song does not start again more than
/// once in one block.
pub fn ScoreImage::highest_milli_bpm(self : ScoreImage) -> Int32 {
  self[HEADER_HIGHEST_TEMPO]
}

///|
pub fn ScoreImage::written_setting(self : ScoreImage, index : Int32) -> Double {
  self.double(HEADER_SETTINGS + 2 * index)
}

///|
/// Where the members of its pattern are, or the length and the parts of its song.
pub fn ScoreImage::body(self : ScoreImage) -> Int32 {
  self[HEADER_BODY]
}

///|
pub fn ScoreImage::source_epoch(self : ScoreImage) -> Int64 {
  self.long(HEADER_SOURCE_EPOCH)
}

///|
/// The length of a song in cycles, over `song_length_den`.
pub fn ScoreImage::song_length_num(self : ScoreImage) -> Int64 {
  self.long(self.body())
}

///|
pub fn ScoreImage::song_length_den(self : ScoreImage) -> Int64 {
  self.long(self.body() + 2)
}

///|
/// How many parts a song has.
pub fn ScoreImage::part_count(self : ScoreImage) -> Int32 {
  self[self.body() + 4]
}

///|
/// The parts of a song in the order of their names, as `part` numbers them.
pub fn ScoreImage::part_by_name(self : ScoreImage, i : Int32) -> PartRow {
  self.part(self[self.body() + 5 + i])
}

///|
pub fn ScoreImage::part(self : ScoreImage, i : Int32) -> PartRow {
  PartRow(self.body() + 5 + self.part_count() + 10 * i)
}

///|
/// Where a song has one of its parts: its name, its section, and the cycles that it is on.
pub(all) struct PartRow(Int32)

///|
/// Where its name is: a length and then the letters, four in a word.
pub fn PartRow::name(self : PartRow, image : ScoreImage) -> Int32 {
  image[self.0]
}

///|
pub fn PartRow::section(self : PartRow, image : ScoreImage) -> SectionRow {
  SectionRow(image[self.0 + 1])
}

///|
pub fn PartRow::start_num(self : PartRow, image : ScoreImage) -> Int64 {
  image.long(self.0 + 2)
}

///|
pub fn PartRow::start_den(self : PartRow, image : ScoreImage) -> Int64 {
  image.long(self.0 + 4)
}

///|
pub fn PartRow::end_num(self : PartRow, image : ScoreImage) -> Int64 {
  image.long(self.0 + 6)
}

///|
pub fn PartRow::end_den(self : PartRow, image : ScoreImage) -> Int64 {
  image.long(self.0 + 8)
}

///|
/// Where a song has one of its sections: what it plays, and how fast. Several parts can
/// play one section.
pub(all) struct SectionRow(Int32)

///|
pub fn SectionRow::pattern(
  self : SectionRow,
  image : ScoreImage,
) -> PatternTable {
  PatternTable(image[self.0])
}

///|
pub fn SectionRow::rate_num(self : SectionRow, image : ScoreImage) -> Int64 {
  image.long(self.0 + 1)
}

///|
pub fn SectionRow::rate_den(self : SectionRow, image : ScoreImage) -> Int64 {
  image.long(self.0 + 3)
}

///|
/// Where a score has a pattern: its node, its members, and its route. A member is what
/// sounds by itself, one layer of all of its stacks.
pub(all) struct PatternTable(Int32)

///|
pub fn PatternTable::root(self : PatternTable, image : ScoreImage) -> Node {
  Node(image[self.0])
}

///|
pub fn PatternTable::member_count(
  self : PatternTable,
  image : ScoreImage,
) -> Int32 {
  image[self.0 + 1]
}

///|
pub fn PatternTable::member_row(
  self : PatternTable,
  image : ScoreImage,
  i : Int32,
) -> MemberRow {
  MemberRow(image[self.0 + 2 + i])
}

///|
/// The number of the member that is at `i` when they are ordered by their keys. Only the
/// one pattern of a score that is not a song has them, since a song starts afresh.
pub fn PatternTable::member_by_key(
  self : PatternTable,
  image : ScoreImage,
  i : Int32,
) -> Int32 {
  image[self.0 + 3 + self.member_count(image) + i]
}

///|
pub fn PatternTable::route(self : PatternTable, image : ScoreImage) -> Route {
  let members = self.member_count(image)
  let ordered = if image.kind() is Pattern { members } else { 0 }
  Route(image[self.0 + 3 + members + ordered])
}

///|
/// Where a score has a member. That of a song has only the layers that it is in. That of
/// a pattern begins with its period, its key and the group of what it plays, by which the
/// member of an edited score is found that goes on with it.
pub(all) struct MemberRow(Int32)

///|
pub fn MemberRow::layers(self : MemberRow, image : ScoreImage) -> LayerPath {
  LayerPath(if image.kind() is Pattern { self.0 + 7 } else { self.0 })
}

///|
/// Where its key is: an address, that says where it is written, and its number there.
pub fn MemberRow::key(self : MemberRow) -> Int32 {
  self.0 + 4
}

///|
pub fn MemberRow::rank_row(self : MemberRow, image : ScoreImage) -> Int32 {
  image[self.0 + 6]
}

///|
pub fn MemberRow::has_period_of(
  self : MemberRow,
  image : ScoreImage,
  other : MemberRow,
  in_image : ScoreImage,
) -> Bool {
  image.long(self.0) == in_image.long(other.0) &&
  image.long(self.0 + 2) == in_image.long(other.0 + 2)
}

///|
/// Which layer to take of each stack on the way down, or all of them.
pub(all) struct LayerPath(Int32)

///|
pub let every_layer : LayerPath = LayerPath(0)

///|
#inline
pub fn LayerPath::is_every_layer(self : LayerPath) -> Bool {
  self.0 == 0
}

///|
/// Of the next stack, or the tone of the next chord.
#inline
pub fn LayerPath::layer(self : LayerPath, image : ScoreImage) -> Int32 {
  image[self.0]
}

///|
/// What is left of it below that stack.
#inline
pub fn LayerPath::below(self : LayerPath) -> LayerPath {
  LayerPath(self.0 + 1)
}

///|
/// What applies to a note, from the inside out: a chain of steps. While its notes can
/// still be in one of several branches it is a table with a route for each of them. The
/// sign says which of the two it is.
pub(all) struct Route(Int32)

///|
/// Nothing applies.
pub let no_route : Route = Route(0)

///|
/// The route in branch `i` of a stack, an `.every` or a `.jux`.
#inline
pub fn Route::branch(self : Route, image : ScoreImage, i : Int32) -> Route {
  if self.0 > 0 {
    Route(image[self.0 + i])
  } else {
    self
  }
}

///|
#inline
pub fn Route::innermost(self : Route) -> RouteStep {
  RouteStep(-self.0)
}

///|
/// A control that is set on a route, or an effect that the notes go into.
pub(all) struct RouteStep(Int32)

///|
#inline
pub fn RouteStep::exists(self : RouteStep) -> Bool {
  self.0 != 0
}

///|
#inline
pub fn RouteStep::outward(self : RouteStep, image : ScoreImage) -> RouteStep {
  RouteStep(image[self.0])
}

///|
/// The number of the effect that stands here, if one does. Its word is below 0, which a
/// node never is.
#inline
pub fn RouteStep::effect(self : RouteStep, image : ScoreImage) -> Int32? {
  let word = image[self.0 + 1]
  if word < 0 {
    Some(-word - 1)
  } else {
    None
  }
}

///|
/// The word by which a route has effect number `effect`, from 0.
pub fn effect_word(effect : Int32) -> Int32 {
  -effect - 1
}

///|
/// The control that is set here. An effect has none.
#inline
pub fn RouteStep::control(self : RouteStep, image : ScoreImage) -> Node {
  Node(image[self.0 + 1])
}

///|
/// The clock on which the value of the control is read.
#inline
pub fn RouteStep::clock(self : RouteStep, image : ScoreImage) -> ClockStep {
  ClockStep(image[self.0 + 2])
}

///|
/// An operation on time that stands outside of a control, from the innermost one out.
pub(all) struct ClockStep(Int32)

///|
#inline
pub fn ClockStep::exists(self : ClockStep) -> Bool {
  self.0 != 0
}

///|
#inline
pub fn ClockStep::outward(self : ClockStep, image : ScoreImage) -> ClockStep {
  ClockStep(image[self.0])
}

///|
#inline
pub fn ClockStep::node(self : ClockStep, image : ScoreImage) -> Node {
  Node(image[self.0 + 1].abs())
}

///|
/// Whether it is the branch of an `.every` that is not changed.
#inline
pub fn ClockStep::is_plain_branch(self : ClockStep, image : ScoreImage) -> Bool {
  image[self.0 + 1] < 0
}

///|
/// Where after `playable_words` a score has what it was measured to need, for the window
/// that starts with `MEASURED_WINDOW` and at the grid `MEASURED_TICKS`. After these words
/// it has the most reads of a follower, for each pool.
pub const MEASURED_TICKS : Int32 = 0

///|
pub const MEASURED_WINDOW : Int32 = 2

///|
pub const MEASURED_ONSET_READS : Int32 = 10

///|
pub const MEASURED_WORDS : Int32 = 13
