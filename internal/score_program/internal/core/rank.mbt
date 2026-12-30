///|
/// Goes through what the members of a pattern play, in the order of a table that the
/// compiler wrote, and gives each a rank. Members of two scores that have one rank play
/// the same.
///
/// A row of the table is a key: its height, its operation, its values, and the ranks of
/// its children. A stack has its layers in lists, which several stacks can share.
struct RankCursor {
  image : ScoreImage
  table : Int32
  ranks : FixedArray[Int32]
  key : Array[Int32]
  pending : Array[Int32]
  mut next : Int32
}

///|
/// Only a pattern has the table. The members of a song start afresh.
pub fn rank_cursor(image : ScoreImage, playable_words : Int32) -> RankCursor {
  let (table, rows) = if image.kind() is Pattern {
    let table = image[playable_words - 1]
    (table, image[table])
  } else {
    (0, 0)
  }
  {
    image,
    table,
    ranks: FixedArray::make(rows, -1),
    key: [],
    pending: [],
    next: 0,
  }
}

///|
pub fn ranks(cursor : RankCursor) -> FixedArray[Int32] {
  cursor.ranks
}

///|
fn RankCursor::read(self : RankCursor) -> Unit {
  let { image, table, ranks, key, pending, .. } = self
  key.clear()
  if self.next == ranks.length() {
    return
  }
  let row = image[table + 1 + self.next]
  let end = row + 4 + image[row + 2]
  for i in row..<end {
    key.push(image[i])
  }
  if @layout.Operation::of_code(image[row + 1]) is Stack {
    // A layer below 0 says where another list of layers is.
    pending.push(image[end])
    while pending.pop() is Some(layer) {
      if layer >= 0 {
        key.push(ranks[layer])
      } else {
        let list = -1 - layer
        for i = image[list]; i > 0; i = i - 1 {
          pending.push(image[list + i])
        }
      }
    }
  } else {
    for i in 0..<image[end - 1] {
      key.push(ranks[image[end + i]])
    }
  }
}

///|
fn RankCursor::take(self : RankCursor, rank : Int32) -> Unit {
  self.ranks[self.next] = rank
  self.next += 1
  self.read()
}

///|
/// The height must precede length even for differently sized keys.
pub fn compare_music(a : Array[Int32], b : Array[Int32]) -> Int32 {
  for i in 0..<a.length().min(b.length()) {
    let order = a[i].compare(b[i])
    if order != 0 {
      return order
    }
  }
  a.length().compare(b.length())
}

///|
/// Inserting unrelated groups preserves the ordering of earlier child
/// ranks. Merge each pair once; never publish these ranks into either slot.
pub fn joint_ranks(a : RankCursor, b : RankCursor) -> Unit {
  a.next = 0
  b.next = 0
  a.read()
  b.read()
  let mut rank = 0
  while !a.key.is_empty() || !b.key.is_empty() {
    let order = if a.key.is_empty() {
      1
    } else if b.key.is_empty() {
      -1
    } else {
      compare_music(a.key, b.key)
    }
    if order <= 0 {
      a.take(rank)
    }
    if order >= 0 {
      b.take(rank)
    }
    rank += 1
  }
}
