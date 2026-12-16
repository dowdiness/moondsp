///|
pub const OVERLAY : Int32 = 12

///|
struct RankCursor {
  words : FixedArray[Int32]
  table : Int32
  ranks : FixedArray[Int32]
  key : Array[Int32]
  pending : Array[Int32]
  mut next : Int32
}

///|
pub fn rank_cursor(words : FixedArray[Int32], used : Int32) -> RankCursor {
  let table = if words[14] == 0 { words[used - 1] } else { 0 }
  {
    words,
    table,
    ranks: FixedArray::make(if words[14] == 0 { words[table] } else { 0 }, -1),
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
  let words = self.words
  self.key.clear()
  if self.next == self.ranks.length() {
    return
  }
  let row = words[self.table + 1 + self.next]
  let end = row + 4 + words[row + 2]
  for i in row..<end {
    self.key.push(words[i])
  }
  if words[row + 1] == OVERLAY {
    self.pending.push(words[end])
    while self.pending.pop() is Some(edge) {
      if edge >= 0 {
        self.key.push(self.ranks[edge])
      } else {
        let pos = -1 - edge
        for i = words[pos]; i > 0; i = i - 1 {
          self.pending.push(words[pos + i])
        }
      }
    }
  } else {
    for i in 0..<words[end - 1] {
      self.key.push(self.ranks[words[end + i]])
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
    let cmp = if a.key.is_empty() {
      1
    } else if b.key.is_empty() {
      -1
    } else {
      compare_music(a.key, b.key)
    }
    if cmp <= 0 {
      a.take(rank)
    }
    if cmp >= 0 {
      b.take(rank)
    }
    rank += 1
  }
}
