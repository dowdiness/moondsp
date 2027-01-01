///|
const SAMPLE_RATE : Int32 = 48000

///|
/// An operation and the frame it comes before. Those of one frame are made in their order.
type Score = Array[(Int32, Operation)]

///|
struct Take {
  samples : Array[Float]
  /// The operations that were made, each with the frame it came before.
  applied : Score
  /// The first frame of each cell after the first.
  hits : Array[Int32]
  mut cell : Double
}

///|
/// What can be seen of a `Cell` before a frame.
type Watch = (Int32, Cell) -> Unit

///|
/// Play `cell` for `frames` frames in blocks of these lengths, over and over. A block is
/// cut at each operation, and the last one where the take ends.
fn Take::Take(
  cell : Cell,
  score : Score,
  frames~ : Int32,
  blocks~ : Array[Int32] = [128],
  watch? : Watch,
) -> Take {
  let take = { samples: [], applied: [], hits: [], cell: 0.0, }
  let mut due = 0
  let mut block = 0
  for at = 0; at < frames; {
    let end = @cmp.minimum(at + blocks[block % blocks.length()], frames)
    block += 1
    for from = at; from < end; {
      while due < score.length() && score[due].0 <= from {
        cell.operate(score[due].1)
        take.applied.push((from, score[due].1))
        due += 1
      }
      let until = if due < score.length() {
        @cmp.minimum(score[due].0, end)
      } else {
        end
      }
      take.render(cell, from, until, watch)
      continue until
    }
    continue end
  }
  take
}

///|
fn Take::render(
  self : Take,
  cell : Cell,
  from : Int32,
  until : Int32,
  watch : Watch?,
) -> Unit {
  for at in from..<until {
    if watch is Some(watch) {
      watch(at, cell)
    }
    if cell.clock.floor() > self.cell {
      self.cell = cell.clock.floor()
      self.hits.push(at)
    }
    self.samples.push(Float::from_double(cell.tick()))
  }
}

///|
/// How two takes of one length differ: the first frame, and the largest difference.
struct Difference {
  first : Int32
  largest : Double
}

///|
fn Take::difference(self : Take, other : Take) -> Difference? {
  let mut first = None
  let mut largest = 0.0
  for at, sample in self.samples {
    let apart = (sample.to_double() - other.samples[at].to_double()).abs()
    if apart > 0.0 && first is None {
      first = Some(at)
    }
    largest = @cmp.maximum(largest, apart)
  }
  first.map(first => { first, largest, })
}
