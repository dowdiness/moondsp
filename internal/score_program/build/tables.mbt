///|
/// What a score that is being compiled has besides its nodes, as fractions and lists.
pub(all) struct ScoreTables(@layout.ScoreImage)

///|
/// What one part of a score plays. A pattern is one part.
pub struct PartTable {
  /// Its node and its route.
  root : @layout.Node
  route : @layout.Route
  members : ReadOnlyArray[MemberTable]
  /// How fast its section goes.
  rate : @time.Rational
}

///|
/// A member of a part: what sounds by itself, one layer of all of its stacks.
pub struct MemberTable {
  /// Which layer of each stack it is in.
  layers : @layout.LayerPath
  /// How many words it takes to find the member of another score that goes on with it.
  comparison_words : Int32
}

///|
pub fn ScoreTables::is_song(self : ScoreTables) -> Bool {
  !(self.0.kind() is Pattern)
}

///|
pub fn ScoreTables::is_repeating_song(self : ScoreTables) -> Bool {
  self.0.kind() is RepeatingSong
}

///|
pub fn ScoreTables::part_count(self : ScoreTables) -> Int32 {
  if self.is_song() {
    self.0.part_count()
  } else {
    1
  }
}

///|
pub fn ScoreTables::member_count(self : ScoreTables) -> Int32 {
  for part in 0..<self.part_count(); sum = 0 {
    continue sum + self.pattern_of(part).member_count(self.0)
  } nobreak {
    sum
  }
}

///|
fn ScoreTables::pattern_of(
  self : ScoreTables,
  part : Int32,
) -> @layout.PatternTable {
  let image = self.0
  if self.is_song() {
    image.part(part).section(image).pattern(image)
  } else {
    PatternTable(image.body())
  }
}

///|
fn fraction(image : @layout.ScoreImage, at : Int32) -> @time.Rational {
  @time.Rational(image.long(at), image.long(at + 2))
}

///|
pub fn ScoreTables::part(self : ScoreTables, part : Int32) -> PartTable {
  let image = self.0
  let pattern = self.pattern_of(part)
  let members = ReadOnlyArray::makei(pattern.member_count(image), i => {
    let row = pattern.member_row(image, i)
    let comparison_words = if self.is_song() {
      0
    } else {
      row.key().address(image).size(image) + 6
    }
    MemberTable::{ layers: row.layers(image), comparison_words, }
  })
  let rate = if self.is_song() {
    let section = image.part(part).section(image)
    @time.Rational(section.rate_num(image), section.rate_den(image))
  } else {
    @time.Rational::from_int(1)
  }
  { root: pattern.root(image), route: pattern.route(image), members, rate, }
}

///|
pub fn ScoreTables::song_length(self : ScoreTables) -> @time.Rational {
  fraction(self.0, self.0.body())
}

///|
/// The cycles that a part of a song is on.
pub fn ScoreTables::cycles_of_part(
  self : ScoreTables,
  part : Int32,
) -> @time.Span {
  let image = self.0
  let row = image.part(part)
  @time.Span(
    @time.Rational(row.start_num(image), row.start_den(image)),
    @time.Rational(row.end_num(image), row.end_den(image)),
  )
}

///|
/// The grid that has the start and the end of a part of a song, and each lap of it.
pub fn ScoreTables::grid_of_part(
  self : ScoreTables,
  part : Int32,
) -> Int64 raise CostError {
  let image = self.0
  let row = image.part(part)
  let lap_den = if self.is_repeating_song() {
    image.long(image.body() + 2)
  } else {
    1L
  }
  placement_grid(row.start_den(image), row.end_den(image), lap_den)
}

///|
/// How many words it takes to compare a part of a song with that of another song.
pub fn ScoreTables::comparison_words_of_part(
  self : ScoreTables,
  part : Int32,
) -> Int32 {
  let image = self.0
  image.name_size(image.part(part).name(image)) + 8
}

///|
/// How many words it takes to compare what the members of a pattern play, for each row of
/// the table that `rank_cursor` reads. A stack with k layers has fewer than k lists.
pub fn ScoreTables::comparison_words_of_ranks(
  self : ScoreTables,
  playable_words : Int32,
) -> Array[Int32] {
  let image = self.0
  let table = image.rank_table(playable_words)
  Array::makei(table.row_count(image), i => {
    let row = table.row(image, i)
    let children = row.arity(image)
    let lists = if row.is_stack(image) { children } else { 0 }
    row.key_end(image) - row.key_start() + children + lists
  })
}
