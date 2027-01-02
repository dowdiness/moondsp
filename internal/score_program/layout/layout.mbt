///|
/// A compiled score, as one row of numbers. First its header, then the nodes of its
/// patterns with their routes, then either the members of one pattern or the sections and
/// parts of a song.
///
/// `song` writes it and `core` plays it. This package says what stands where for both. What
/// is written at once has a record with the numbers of it, `to_words`. What is filled in
/// later has a place, `…_slot`.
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
const HEADER_SETTINGS : Int32 = 1

///|
const HEADER_KIND : Int32 = 13

///|
/// Where `ScoreImage::body` stands.
pub const BODY_SLOT : Int32 = 14

///|
const HEADER_SOURCE_EPOCH : Int32 = 15

///|
/// What a score begins with.
pub(all) struct HeaderRecord {
  /// In thousandths of a beat per minute.
  milli_bpm : Int32
  /// In the order in which `ScoreImage::written_setting` numbers them.
  settings : FixedArray[Double]
  kind : ScoreKind
  /// The serial of the text that the score was read from.
  source_epoch : Int64
}

///|
pub fn HeaderRecord::to_words(self : HeaderRecord) -> Array[Int32] {
  let words = [self.milli_bpm]
  for setting in self.settings {
    push_double(words, setting)
  }
  // The body is written last.
  words.append([self.kind.code(), 0])
  push_long(words, self.source_epoch)
  words
}

///|
fn ScoreKind::code(self : ScoreKind) -> Int32 {
  match self {
    Pattern => 0
    Song => 1
    RepeatingSong => 2
  }
}

///|
pub fn ScoreImage::kind(self : ScoreImage) -> ScoreKind {
  match self[HEADER_KIND] {
    0 => Pattern
    1 => Song
    2 => RepeatingSong
    _ => abort("not a kind of score")
  }
}

///|
pub fn ScoreImage::milli_bpm(self : ScoreImage) -> Int32 {
  self[HEADER_TEMPO]
}

///|
pub fn ScoreImage::written_setting(self : ScoreImage, index : Int32) -> Double {
  self.double(HEADER_SETTINGS + 2 * index)
}

///|
/// Where the members of its pattern are, or the length and the parts of its song.
pub fn ScoreImage::body(self : ScoreImage) -> Int32 {
  self[BODY_SLOT]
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
/// What a song has besides its sections. The names of its parts are written before it.
pub(all) struct SongRecord {
  length : (Int64, Int64)
  parts : Array[PartRecord]
  /// The numbers of the parts in the order of their names.
  by_name : Array[Int32]
}

///|
pub(all) struct PartRecord {
  name : Int32
  section : SectionRow
  start : (Int64, Int64)
  end : (Int64, Int64)
}

///|
pub fn SongRecord::to_words(self : SongRecord) -> Array[Int32] {
  let words = []
  push_fraction(words, self.length)
  words.push(self.parts.length())
  words.append(self.by_name)
  for part in self.parts {
    words.append([part.name, part.section.0])
    push_fraction(words, part.start)
    push_fraction(words, part.end)
  }
  words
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
pub fn section_words(
  pattern : PatternTable,
  rate~ : (Int64, Int64),
) -> Array[Int32] {
  let words = [pattern.0]
  push_fraction(words, rate)
  words
}

///|
/// Letters as a score has them: how many, and then four in a word, the first one highest.
/// So comparing the words orders names by length and then by letters. The names of Mini
/// have only letters that fit.
pub fn name_words(name : String) -> Array[Int32] {
  let words = [name.length()]
  for i = 0; i < name.length(); i = i + 4 {
    let mut word = 0
    for j in 0..<(name.length() - i).min(4) {
      word = word | (name[i + j].to_int() << (24 - 8 * j))
    }
    words.push(word)
  }
  words
}

///|
/// The name at `at`, which `name_words` wrote.
pub fn ScoreImage::name_text(self : ScoreImage, at : Int32) -> String {
  let text = StringBuilder()
  for i in 0..<self[at] {
    let letter = (self[at + 1 + i / 4] >> (24 - 8 * (i % 4))) & 0xFF
    text.write_char(letter.unsafe_to_char())
  }
  text.to_string()
}

///|
/// How many words the name at `at` has.
pub fn ScoreImage::name_size(self : ScoreImage, at : Int32) -> Int32 {
  1 + (self[at] + 3) / 4
}

///|
/// Where a score has a pattern: its node, its members, and its route. A member is what
/// sounds by itself, one layer of all of its stacks.
pub(all) struct PatternTable(Int32)

///|
/// A pattern with `members`. Its members, their order and its route are filled in.
pub fn pattern_words(
  root : Node,
  members~ : Int32,
  is_song~ : Bool,
) -> Array[Int32] {
  let table = PatternTable(0)
  let words = Array::make(table.route_slot(members, is_song~) + 1, 0)
  words[0] = root.0
  words[1] = members
  words
}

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
#inline
pub fn PatternTable::member_slot(self : PatternTable, i : Int32) -> Int32 {
  self.0 + 2 + i
}

///|
pub fn PatternTable::member_row(
  self : PatternTable,
  image : ScoreImage,
  i : Int32,
) -> MemberRow {
  MemberRow(image[self.member_slot(i)])
}

///|
/// Where the first of the numbers that `member_by_key` reads stands.
pub fn PatternTable::order_slot(self : PatternTable, members : Int32) -> Int32 {
  self.member_slot(members)
}

///|
/// The number of the member that is at `i` when they are ordered by their keys. Only the
/// one pattern of a score that is not a song has them, since a song starts afresh.
pub fn PatternTable::member_by_key(
  self : PatternTable,
  image : ScoreImage,
  i : Int32,
) -> Int32 {
  image[self.order_slot(self.member_count(image)) + i]
}

///|
pub fn PatternTable::route_slot(
  self : PatternTable,
  members : Int32,
  is_song~ : Bool,
) -> Int32 {
  self.order_slot(members) + (if is_song { 0 } else { members })
}

///|
pub fn PatternTable::route(self : PatternTable, image : ScoreImage) -> Route {
  let members = self.member_count(image)
  let is_song = !(image.kind() is Pattern)
  Route(image[self.route_slot(members, is_song~)])
}

///|
/// Where a score has a member. That of a song has only the layers that it is in. That of
/// a pattern begins with its period, its key and the group of what it plays, by which the
/// member of an edited score is found that goes on with it.
pub(all) struct MemberRow(Int32)

///|
/// A member of a pattern that is not in a song, before its key has an address and it has a
/// group. `number` tells members with one address apart.
pub fn member_words(
  period~ : (Int64, Int64),
  number~ : Int32,
  layers~ : Array[Int32],
) -> Array[Int32] {
  let words = []
  push_fraction(words, period)
  words.append([0, number, 0])
  words.append(layers)
  words
}

///|
pub fn MemberRow::layers(self : MemberRow, image : ScoreImage) -> LayerPath {
  LayerPath(if image.kind() is Pattern { self.0 + 7 } else { self.0 })
}

///|
pub fn MemberRow::key(self : MemberRow) -> MemberKey {
  MemberKey(self.0 + 4)
}

///|
/// Where the number of the group is that `rank_row` reads.
pub fn MemberRow::group_slot(self : MemberRow) -> Int32 {
  self.0 + 6
}

///|
pub fn MemberRow::rank_row(self : MemberRow, image : ScoreImage) -> Int32 {
  image[self.group_slot()]
}

///|
/// After how many cycles its notes come again, over `period_den`.
pub fn MemberRow::period_num(self : MemberRow, image : ScoreImage) -> Int64 {
  image.long(self.0)
}

///|
pub fn MemberRow::period_den(self : MemberRow, image : ScoreImage) -> Int64 {
  image.long(self.0 + 2)
}

///|
pub fn MemberRow::has_period_of(
  self : MemberRow,
  image : ScoreImage,
  other : MemberRow,
  in_image : ScoreImage,
) -> Bool {
  self.period_num(image) == other.period_num(in_image) &&
  self.period_den(image) == other.period_den(in_image)
}

///|
/// Where a member has its key: an address, that says where it is written, and its number
/// there. It begins with the place of the address.
pub(all) struct MemberKey(Int32)

///|
pub fn MemberKey::address(self : MemberKey, image : ScoreImage) -> Address {
  Address(image[self.0])
}

///|
pub fn MemberKey::number(self : MemberKey, image : ScoreImage) -> Int32 {
  image[self.0 + 1]
}

///|
/// Where a score has an address. Its words mean nothing here but whether two are the same.
pub(all) struct Address(Int32)

///|
pub fn address_words(words : Array[Int32]) -> Array[Int32] {
  [words.length(), ..words]
}

///|
/// How many words it has, with this number itself.
pub fn Address::size(self : Address, image : ScoreImage) -> Int32 {
  1 + image[self.0]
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
/// The route in branch `i` of a stack, an `.every` or a `.jux`, or in step `i` of a
/// sequence.
#inline
pub fn Route::branch(self : Route, image : ScoreImage, i : Int32) -> Route {
  if self.is_table() {
    Route(image[self.branch_slot(i)])
  } else {
    self
  }
}

///|
/// Whether its notes can still be in one of several branches.
pub fn Route::is_table(self : Route) -> Bool {
  self.0 > 0
}

///|
/// The table of routes at `at`, which has one for each branch.
pub fn Route::table(at : Int32) -> Route {
  Route(at)
}

///|
#inline
pub fn Route::branch_slot(self : Route, i : Int32) -> Int32 {
  self.0 + i
}

///|
/// The chain of steps from `innermost` out, or no step.
pub fn Route::chain(innermost : RouteStep) -> Route {
  Route(-innermost.0)
}

///|
#inline
pub fn Route::innermost(self : Route) -> RouteStep {
  RouteStep(-self.0)
}

///|
/// A control that is set on a route, or an effect that the notes go into.
#derive(Eq, Hash)
pub(all) struct RouteStep(Int32)

///|
pub let no_step : RouteStep = RouteStep(0)

///|
/// A step as it is written.
pub(all) struct StepRecord {
  outward : RouteStep
  stands : StepStands
  clock : ClockStep
}

///|
pub(all) enum StepStands {
  Control(Node)
  /// By its number, from 0.
  Effect(Int32)
}

///|
pub fn StepRecord::to_words(self : StepRecord) -> Array[Int32] {
  let stands = match self.stands {
    Control(node) => node.0
    Effect(effect) => -effect - 1
  }
  [self.outward.0, stands, self.clock.0]
}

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
#derive(Eq, Hash)
pub(all) struct ClockStep(Int32)

///|
pub let no_clock : ClockStep = ClockStep(0)

///|
/// What a clock goes through.
pub(all) enum ClockStands {
  Operation(Node)
  /// The branch of an `.every` that is not changed. The changed one is an `Operation`.
  PlainBranch(Node)
  /// A step of a sequence.
  Step(Node, Int32)
}

///|
pub fn clock_words(stands : ClockStands, outward~ : ClockStep) -> Array[Int32] {
  match stands {
    Operation(node) => [outward.0, node.0]
    PlainBranch(node) => [outward.0, -node.0]
    Step(node, step) => [outward.0, node.0, step]
  }
}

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
/// Which step of a sequence it is. No other clock has one.
#inline
pub fn ClockStep::step(self : ClockStep, image : ScoreImage) -> Int32 {
  image[self.0 + 2]
}

///|
/// Where a score has what it was measured to need, after all that plays. A player asks for
/// the reads and the tempo. `scripts/score_admission/check-work.mjs` compares the rest with
/// what playing costs.
pub(all) struct MeasuredRow(Int32)

///|
pub(all) struct MeasuredRecord {
  /// How many ticks a cycle has.
  ticks : Int64
  node_visits : Int32
  note_visits : Int32
  notes_made : Int32
  notes : Int32
  onset_reads : Int32
  depth : Int32
  /// The fastest tempo, in thousandths of a beat per minute, at which a song does not
  /// start again more than once in one block.
  highest_milli_bpm : Int32
  /// The most reads of a note that sounds, for each pool.
  follower_reads : FixedArray[Int32]
}

///|
pub fn MeasuredRecord::to_words(self : MeasuredRecord) -> Array[Int32] {
  let words = []
  push_long(words, self.ticks)
  words.append([
    self.node_visits,
    self.note_visits,
    self.notes_made,
    self.notes,
    self.onset_reads,
    self.depth,
    self.highest_milli_bpm,
  ])
  words.append(self.follower_reads)
  words
}

///|
pub fn MeasuredRow::ticks(self : MeasuredRow, image : ScoreImage) -> Int64 {
  image.long(self.0)
}

///|
pub fn MeasuredRow::node_visits(
  self : MeasuredRow,
  image : ScoreImage,
) -> Int32 {
  image[self.0 + 2]
}

///|
pub fn MeasuredRow::note_visits(
  self : MeasuredRow,
  image : ScoreImage,
) -> Int32 {
  image[self.0 + 3]
}

///|
pub fn MeasuredRow::notes_made(self : MeasuredRow, image : ScoreImage) -> Int32 {
  image[self.0 + 4]
}

///|
pub fn MeasuredRow::notes(self : MeasuredRow, image : ScoreImage) -> Int32 {
  image[self.0 + 5]
}

///|
pub fn MeasuredRow::onset_reads(
  self : MeasuredRow,
  image : ScoreImage,
) -> Int32 {
  image[self.0 + 6]
}

///|
pub fn MeasuredRow::depth(self : MeasuredRow, image : ScoreImage) -> Int32 {
  image[self.0 + 7]
}

///|
pub fn MeasuredRow::highest_milli_bpm(
  self : MeasuredRow,
  image : ScoreImage,
) -> Int32 {
  image[self.0 + 8]
}

///|
pub fn MeasuredRow::follower_reads(
  self : MeasuredRow,
  image : ScoreImage,
  pool : Int32,
) -> Int32 {
  image[self.0 + 9 + pool]
}
