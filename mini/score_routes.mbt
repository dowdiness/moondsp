///|
/// Only expression transforms introduce buses. Notation inside a literal
/// or a provider never introduces another binding.
priv enum BusPlan {
  NoBuses
  Bind(Int32, @control.Control, BusPlan)
  Mapped(Int32, BusPlan)
  Layers(Int32, Array[WrittenNode])
  Gated(Int32, BusPlan, BusPlan)
  Stereo(Int32, BusPlan, BusPlan)
  Sliced(Int32, BusPlan)
}

///|
fn Instruction::bus_plan(self : Instruction, offset : Int32) -> BusPlan {
  match self {
    Scalar(c, key, _) | Control(c, _, key) => Bind(offset, key, c.buses)
    Stack(children) =>
      if children.any(c => !(c.buses is NoBuses)) {
        Layers(offset, children)
      } else {
        NoBuses
      }
    Every(a, b, _) | Jux(a, b) => {
      if a.buses is NoBuses && b.buses is NoBuses {
        return NoBuses
      }
      if self is Every(_, _, _) {
        Gated(offset, a.buses, b.buses)
      } else {
        Stereo(offset, a.buses, b.buses)
      }
    }
    Fast(c, _)
    | Slow(c, _)
    | Rev(c)
    | Iter(c, _)
    | LoopCycle(c, _)
    | Scramble(c, _) =>
      if c.buses is NoBuses {
        NoBuses
      } else {
        Mapped(offset, c.buses)
      }
    Slice(c, _, _) =>
      if c.buses is NoBuses {
        NoBuses
      } else {
        Sliced(offset, c.buses)
      }
    Ply(c, _) | Degrade(c, _, _) | Reference(c, _, _) | Instruments(c, _) =>
      c.buses
    Frame(_, _)
    | Sequence(_)
    | Weighted(_)
    | Euclid(_, _)
    | Silence(_)
    | Hit(_, _, _)
    | Sample(_, _, _)
    | Note(_, _, _)
    | Chord(_, _, _)
    | Voice(_, _)
    | Number(_, _, _)
    | SliceIndex(_, _, _)
    | Signal(_, _, _, _) => NoBuses
  }
}

///|
priv struct RouteVisit {
  node : BusPlan
  destination : Int32
  clock : Int32
  depth : Int32
  bindings : Int32
  fixed_pan : Bool
  fixed_slice : Bool
}

///|
/// Positive routes fork alongside stack/every/jux. A nonpositive route
/// applies to the entire subtree: zero means no controls, -p names a chain
/// of providers from inner to outer. The chain captures the clock *at* each
/// merge, never the transforms inside its event operand.
fn ScoreWriter::write_routes(
  self : ScoreWriter,
  root : WrittenNode,
  destination : Int32,
  at : Int32,
) -> Unit raise SourceProblem {
  let pending : Array[RouteVisit] = [
    {
      node: root.buses,
      destination,
      clock: 0,
      depth: 0,
      bindings: 0,
      fixed_pan: false,
      fixed_slice: false,
    },
  ]
  let seen : Map[(Int32, Int32, Int32, Bool, Bool), Int32] = Map([])
  while pending.pop() is Some(visit) {
    let { node, destination, clock, bindings, fixed_pan, fixed_slice, depth, } = visit
    // Depth-first order finishes a destination before a sibling can reuse it:
    // every child instruction precedes its parent, so no ancestor can match.
    if node
      is (Bind(op, _, _)
      | Mapped(op, _)
      | Layers(op, _)
      | Sliced(op, _)
      | Gated(op, _, _)
      | Stereo(op, _, _)) {
      let context = (op, clock, bindings, fixed_pan, fixed_slice)
      if seen.get(context) is Some(previous) {
        self.words[destination] = self.words[previous]
        continue
      }
      seen[context] = destination
    }
    // Map instructions are shared with event dispatch. A negative every
    // offset selects the plain branch; a positive one selects the changed one.
    fn mapped(op : Int32) -> Int32 raise SourceProblem {
      guard depth < PLAYBACK_DEPTH_LIMIT else {
        raise OverLimit(Nesting(PLAYBACK_DEPTH_LIMIT))
      }
      let link = self.reserve(2, at)
      self.words[link] = clock
      self.words[link + 1] = op
      link
    }
    match node {
      NoBuses => self.words[destination] = -bindings
      Sliced(_, child) =>
        pending.push({ ..visit, node: child, fixed_slice: true, })
      Mapped(op, child) =>
        pending.push({
          ..visit,
          node: child,
          clock: mapped(op),
          depth: depth + 1,
        })
      Bind(op, key, child) => {
        if (fixed_pan && key == Pan) ||
          (fixed_slice && (key == Begin || key == End)) {
          pending.push({ ..visit, node: child, })
          continue
        }
        let link = self.reserve(3, at)
        self.words[link] = bindings
        self.words[link + 1] = op
        self.words[link + 2] = clock
        pending.push({ ..visit, node: child, bindings: link, })
      }
      Layers(_, children) => {
        let table = self.reserve(children.length(), at)
        self.words[destination] = table
        for i, child in children {
          pending.push({ ..visit, node: child.buses, destination: table + i, })
        }
      }
      Gated(_, plain, changed) | Stereo(_, plain, changed) => {
        let table = self.reserve(2, at)
        self.words[destination] = table
        for i, child in [plain, changed] {
          let path = if node is Gated(op, _, _) && !(child is NoBuses) {
            mapped(if i == 0 { -op } else { op })
          } else {
            clock
          }
          pending.push({
            ..visit,
            node: child,
            destination: table + i,
            clock: path,
            depth: if path == clock {
              depth
            } else {
              depth + 1
            },
            fixed_pan: fixed_pan || node is Stereo(_, _, _),
          })
        }
      }
    }
  }
}
