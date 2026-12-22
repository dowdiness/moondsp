///|
/// Only an untransformed overlay concatenates its operands. Its height is
/// one above its tallest logical operand, regardless of physical grouping.
priv struct MusicNode {
  tag : Int32
  values : Array[Int32]
  children : Array[Int32]
  height : Int32
  arity : Int32
}

///|
priv struct MusicGraph {
  nodes : Array[MusicNode]
  whole : Map[Int32, Int32]
  members : Array[(Int32, Int32)]
  keys : Array[Int32]
  mut index_start : Int32
}

///|
using @build {compare_member_keys, compare_music, member_choices, score_i64}

///|
const OVERLAY : Int32 = @build.OVERLAY

///|
fn MusicGraph::add(
  self : MusicGraph,
  tag : Int32,
  values : Array[Int32],
  children : Array[Int32],
) -> Int32 {
  let mut height = 0
  let mut arity = 0
  for child in children {
    let node = self.nodes[child]
    if tag == OVERLAY && node.tag == OVERLAY {
      height = height.max(node.height)
      arity = add_visits(arity, node.arity)
    } else {
      height = height.max(node.height + 1)
      arity = add_visits(arity, 1)
    }
  }
  let id = self.nodes.length()
  self.nodes.push({ tag, values, children, height, arity, })
  id
}

///|
fn MusicGraph::overlay(self : MusicGraph, children : Array[Int32]) -> Int32 {
  let live = children.filter(i => self.nodes[i].tag != 0)
  match live {
    [] => self.add(0, [], [])
    [one] => one
    _ => self.add(OVERLAY, [], live)
  }
}

///|
/// Ranks are meaningful only within a single ordering. Sort a level after
/// all its operands have ranks. Only overlay roots consumed by a non-overlay
/// need a rank: ranking every prefix of a skewed stack would be quadratic.
fn MusicGraph::ordered_groups(
  self : MusicGraph,
  at : Int32,
) -> (FixedArray[Int32], Array[Int32]) raise SourceProblem {
  let nodes = self.nodes
  let needed = FixedArray::make(nodes.length(), false)
  for (_, root) in self.members {
    needed[root] = true
  }
  let mut remaining = CONSTRUCTION_LIMIT
  for i = nodes.length() - 1; i >= 0; i = i - 1 {
    let node = nodes[i]
    if node.tag == OVERLAY {
      if needed[i] {
        guard node.arity <= remaining else {
          raise OverLimit(ConstructionWork(at))
        }
        remaining -= node.arity
      }
      for child in node.children {
        if nodes[child].tag != OVERLAY {
          needed[child] = true
        }
      }
    } else {
      for child in node.children {
        needed[child] = true
      }
    }
  }
  let order = [ for i in 0..<nodes.length() if needed[i] => i ]
  order.sort_by((a, b) => nodes[a].height.compare(nodes[b].height))
  let ranks = FixedArray::make(nodes.length(), -1)
  let groups : Array[Int32] = []
  let mut key_words = SCORE_COMPARE_WORDS
  let mut first = 0
  while first < order.length() {
    let height = nodes[order[first]].height
    let level : Array[(Array[Int32], Int32)] = []
    while first < order.length() && nodes[order[first]].height == height {
      let id = order[first]
      let node = nodes[id]
      let size = 4 + node.values.length() + node.arity
      guard size <= key_words else { raise OverLimit(ConstructionWork(at)) }
      key_words -= size
      let key = [height, node.tag, node.values.length()]
      key.append(node.values)
      key.push(node.arity)
      let pending = [id]
      while pending.pop() is Some(i) {
        if i == id || (node.tag == OVERLAY && nodes[i].tag == OVERLAY) {
          let edges = nodes[i].children
          for j = edges.length() - 1; j >= 0; j = j - 1 {
            pending.push(edges[j])
          }
        } else {
          key.push(ranks[i])
        }
      }
      level.push((key, id))
      first += 1
    }
    level.sort_by((a, b) => compare_music(a.0, b.0))
    for j, (key, id) in level {
      if j == 0 || key != level[j - 1].0 {
        groups.push(id)
      }
      ranks[id] = groups.length() - 1
    }
  }
  (ranks, groups)
}

///|
fn MusicGraph::write_index(
  self : MusicGraph,
  writer : ScoreWriter,
  at : Int32,
) -> Unit raise SourceProblem {
  let nodes = self.nodes
  let (ranks, groups) = self.ordered_groups(at)
  for (slot, id) in self.members {
    writer.words[slot] = ranks[id]
  }
  if self.index_start >= 0 && !self.keys.is_empty() {
    // Disambiguate only identical `(address, base_ordinal, period, content_rank)`
    // duplicates so distinct layers sharing a base address stay independent.
    let counts : Map[String, Int32] = Map([])
    for key in self.keys {
      let addr = writer.words[key]
      let base_ord = writer.words[key + 1]
      let rank = writer.words[key + 2]
      let buf = StringBuilder()
      let addr_len = writer.words[addr]
      buf.write_string("\{addr_len}")
      for k in 1..<=addr_len {
        buf.write_string(":\{writer.words[addr + k]}")
      }
      buf.write_string(
        "|\{base_ord}|\{writer.words[key - 4]}:\{writer.words[key - 3]}:\{writer.words[key - 2]}:\{writer.words[key - 1]}|\{rank}",
      )
      let bucket = buf.to_string()
      let dup = counts.get(bucket).unwrap_or(0)
      counts[bucket] = dup + 1
      if dup > 0 {
        writer.words[key + 1] = base_ord + dup * (SLOT_MEMBER_LIMIT + 1)
      }
    }
    let order = Array::makei(self.keys.length(), i => i)
    order.sort_by((a, b) => {
      compare_member_keys(
        writer.words,
        self.keys[a],
        writer.words,
        self.keys[b],
      )
    })
    for pos, row in order {
      writer.words[self.index_start + pos] = row
    }
  }
  // A negative edge points into a shared concatenation. Nonnegative edges
  // are dense local group numbers, including references to opaque operations.
  let ropes = FixedArray::make(nodes.length(), 0)
  for i, node in nodes {
    if node.tag != OVERLAY {
      continue
    }
    let pos = writer.reserve(1 + node.children.length(), at)
    ropes[i] = -1 - pos
    writer.words[pos] = node.children.length()
    for j, child in node.children {
      writer.words[pos + 1 + j] = if nodes[child].tag == OVERLAY {
        ropes[child]
      } else {
        ranks[child]
      }
    }
  }
  let table = writer.reserve(1 + groups.length(), at)
  writer.words[table] = groups.length()
  for i, id in groups {
    let node = nodes[id]
    let size = node.values.length()
    let edges = if node.tag == OVERLAY {
      [ropes[id]]
    } else {
      node.children.map(c => ranks[c])
    }
    let row = writer.reserve(4 + size + edges.length(), at)
    writer.words[table + 1 + i] = row
    writer.words[row] = node.height
    writer.words[row + 1] = node.tag
    writer.words[row + 2] = size
    for j, value in node.values {
      writer.words[row + 3 + j] = value
    }
    writer.words[row + 3 + size] = node.arity
    for j, edge in edges {
      writer.words[row + 4 + size + j] = edge
    }
  }
  let footer = writer.reserve(1, at)
  writer.words[footer] = table
}
