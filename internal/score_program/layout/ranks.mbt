///|
/// Where the pattern of a score that is not a song has what its members play, in groups
/// that play the same. A row is a key: its height, its operation, its values, and the
/// numbers of the rows of its children, which stand before it. A stack has its layers in lists, which
/// several stacks can share.
pub(all) struct RankTable(Int32)

///|
/// The last word that plays says where it is.
pub fn ScoreImage::rank_table(
  self : ScoreImage,
  playable_words : Int32,
) -> RankTable {
  RankTable(self[playable_words - 1])
}

///|
/// A table with `rows`, which are filled in.
pub fn rank_table_words(rows : Int32) -> Array[Int32] {
  [rows, ..Array::make(rows, 0)]
}

///|
pub fn RankTable::row_count(self : RankTable, image : ScoreImage) -> Int32 {
  image[self.0]
}

///|
pub fn RankTable::row(
  self : RankTable,
  image : ScoreImage,
  i : Int32,
) -> RankRow {
  RankRow(image[self.row_slot(i)])
}

///|
pub fn RankTable::row_slot(self : RankTable, i : Int32) -> Int32 {
  self.0 + 1 + i
}

///|
pub(all) struct RankRow(Int32)

///|
pub(all) struct RankRecord {
  height : Int32
  operation : Operation
  values : Array[Int32]
  /// How many children it has. A stack has one word, the list of them.
  arity : Int32
  children : Array[Layer]
}

///|
/// A row, or a list of layers.
pub(all) enum Layer {
  Row(Int32)
  List(LayerList)
}

///|
fn Layer::code(self : Layer) -> Int32 {
  match self {
    Row(row) => row
    List(list) => -1 - list.0
  }
}

///|
pub fn RankRecord::to_words(self : RankRecord) -> Array[Int32] {
  [..self.key(), ..self.children.map(child => child.code())]
}

///|
/// What two rows are compared by before their children.
pub fn RankRecord::key(self : RankRecord) -> Array[Int32] {
  [
    self.height,
    self.operation.code(),
    self.values.length(),
    ..self.values,
    self.arity,
  ]
}

///|
/// The words of `RankRecord::key` are from here to `key_end`.
pub fn RankRow::key_start(self : RankRow) -> Int32 {
  self.0
}

///|
pub fn RankRow::key_end(self : RankRow, image : ScoreImage) -> Int32 {
  self.0 + 4 + image[self.0 + 2]
}

///|
pub fn RankRow::is_stack(self : RankRow, image : ScoreImage) -> Bool {
  operations[image[self.0 + 1]] is Stack
}

///|
pub fn RankRow::arity(self : RankRow, image : ScoreImage) -> Int32 {
  image[self.key_end(image) - 1]
}

///|
/// Child `i`, or the one list of a stack at 0.
pub fn RankRow::child(self : RankRow, image : ScoreImage, i : Int32) -> Int32 {
  image[self.key_end(image) + i]
}

///|
pub(all) struct LayerList(Int32)

///|
/// The list that `code` says, or none if it is a row.
pub fn LayerList::of_code(code : Int32) -> LayerList? {
  if code < 0 {
    Some(LayerList(-1 - code))
  } else {
    None
  }
}

///|
pub fn layer_list_words(layers : Array[Layer]) -> Array[Int32] {
  [layers.length(), ..layers.map(layer => layer.code())]
}

///|
pub fn LayerList::length(self : LayerList, image : ScoreImage) -> Int32 {
  image[self.0]
}

///|
pub fn LayerList::layer(
  self : LayerList,
  image : ScoreImage,
  i : Int32,
) -> Int32 {
  image[self.0 + 1 + i]
}
