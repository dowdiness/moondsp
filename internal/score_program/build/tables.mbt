///|
/// What a score that is being compiled has besides its nodes. `song` writes the numbers,
/// and asks here for what they say, since it cannot see the types of `core`.
pub(all) struct ScoreTables(FixedArray[Int32])

///|
/// What one part of a score plays. A pattern is one part.
pub struct PartTable {
  /// Its node and its route.
  root : Int32
  route : Int32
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
fn ScoreTables::image(self : ScoreTables) -> @layout.ScoreImage {
  ScoreImage(self.0)
}

///|
pub fn ScoreTables::is_song(self : ScoreTables) -> Bool {
  !(self.image().kind() is Pattern)
}

///|
pub fn ScoreTables::is_repeating_song(self : ScoreTables) -> Bool {
  self.image().kind() is RepeatingSong
}

///|
pub fn ScoreTables::part_count(self : ScoreTables) -> Int32 {
  if self.is_song() {
    self.image().part_count()
  } else {
    1
  }
}

///|
pub fn ScoreTables::member_count(self : ScoreTables) -> Int32 {
  for part in 0..<self.part_count(); sum = 0 {
    continue sum + self.pattern_of(part).member_count(self.image())
  } nobreak {
    sum
  }
}

///|
fn ScoreTables::pattern_of(
  self : ScoreTables,
  part : Int32,
) -> @layout.PatternTable {
  let image = self.image()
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
  let image = self.image()
  let pattern = self.pattern_of(part)
  let members = ReadOnlyArray::makei(pattern.member_count(image), i => {
    let row = pattern.member_row(image, i)
    let comparison_words = if self.is_song() {
      0
    } else {
      image[image[row.key()]] + 7
    }
    MemberTable::{ layers: row.layers(image), comparison_words, }
  })
  let rate = if self.is_song() {
    let section = image.part(part).section(image)
    @time.Rational(section.rate_num(image), section.rate_den(image))
  } else {
    @time.Rational::from_int(1)
  }
  { root: pattern.root(image).0, route: pattern.route(image).0, members, rate, }
}

///|
pub fn ScoreTables::song_length(self : ScoreTables) -> @time.Rational {
  fraction(self.image(), self.image().body())
}

///|
/// The cycles that a part of a song is on.
pub fn ScoreTables::cycles_of_part(
  self : ScoreTables,
  part : Int32,
) -> @time.Span {
  let image = self.image()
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
  let image = self.image()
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
  let image = self.image()
  let letters = image[image.part(part).name(image)]
  1 + (letters + 3) / 4 + 8
}

///|
/// How many words it takes to compare what the members of a pattern play, for each row of
/// the table that `rank_cursor` reads. A stack with k layers has fewer than k lists.
pub fn ScoreTables::comparison_words_of_ranks(
  self : ScoreTables,
  playable_words : Int32,
) -> Array[Int32] {
  let image = self.image()
  let table = image[playable_words - 1]
  Array::makei(image[table], i => {
    let row = image[table + 1 + i]
    let values = image[row + 2]
    let children = image[row + 3 + values]
    let lists = if image[row + 1] == @layout.TAG_STACK { children } else { 0 }
    4 + values + children + lists
  })
}

///|
pub fn compare_member_keys(
  a : FixedArray[Int32],
  x : Int32,
  b : FixedArray[Int32],
  y : Int32,
) -> Int32 {
  @core.compare_member_keys(ScoreImage(a), x, ScoreImage(b), y)
}

///|
pub fn rank_cursor(
  words : FixedArray[Int32],
  playable_words : Int32,
) -> @core.RankCursor {
  @core.rank_cursor(ScoreImage(words), playable_words)
}

///|
pub fn follower_read_cost(
  words : FixedArray[Int32],
  route : Int32,
  controls : ReadOnlyArray[@control.Control],
) -> Int32 {
  @core.follower_read_cost(ScoreImage(words), Route(route), controls)
}

///|
pub fn effect_on_route(words : FixedArray[Int32], route : Int32) -> Int32? {
  @core.effect_on_route(ScoreImage(words), Route(route))
}

///|
pub fn effect_read_cost(
  words : FixedArray[Int32],
  marks : ReadOnlyArray[Int32],
  settings : ReadOnlyArray[Int32],
) -> Int32 {
  @core.effect_read_cost(ScoreImage(words), marks, settings)
}

///|
pub fn mark_sets(
  words : FixedArray[Int32],
  mark : Int32,
  controls : ArrayView[@control.Control],
) -> Bool {
  @core.mark_sets(ScoreImage(words), RouteStep(mark), controls)
}
