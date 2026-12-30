///|
/// Only expression transforms introduce buses. Notation inside a literal
/// or a provider never introduces another binding.
priv enum BusPlan {
  NoBuses
  Bind(Int32, @score.ScoreControl, BusPlan)
  Mapped(Int32, BusPlan)
  /// With the stack that it is, if each side has effects of its own.
  Layers(Int32, Array[WrittenNode], Int32?)
  Gated(Int32, BusPlan, BusPlan)
  Stereo(Int32, BusPlan, BusPlan)
  Sliced(Int32, BusPlan)
  /// All that is in it goes through an effect. The array has what reads each value in its
  /// brackets.
  Placed(
    @identity.SourceAtomId,
    PlacedEffect,
    ReadOnlyArray[Int32],
    WrittenNode,
  )
}

///|
fn BusPlan::has_effect(self : BusPlan) -> Bool {
  match self {
    NoBuses => false
    Placed(_) => true
    Layers(_, children, _) => children.any(child => child.has_effect)
    Bind(_, _, child) | Mapped(_, child) | Sliced(_, child) =>
      child.has_effect()
    Gated(_, a, b) | Stereo(_, a, b) => a.has_effect() || b.has_effect()
  }
}

///|
fn Instruction::bus_plan(self : Instruction, offset : Int32) -> BusPlan {
  match self {
    Control(c, key, _) => Bind(offset, key, c.buses)
    Stack(children, stack) =>
      if children.any(c => !(c.buses is NoBuses)) {
        let apart = match stack {
          Some({ id, sides: Apart, }) => Some(id)
          _ => None
        }
        Layers(offset, children, apart)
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
    | Shift(c, _)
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
    Ply(c, _)
    | Degrade(c, _, _)
    | Reference(c, _, _)
    | Instruments(c, _)
    | Given(c, _) => c.buses
    Frame(_, _)
    | Sequence(_)
    | Weighted(_)
    | Euclid(_, _)
    | Silence(_)
    | Note(_, _, _)
    | Chord(_, _, _, _)
    | Voice(_, _)
    | Number(_, _)
    | SliceIndex(_, _, _)
    | Signal(_, _, _) => NoBuses
  }
}

///|
/// The word of a control that pans to side `side` of a `.jux`.
fn ScoreWriter::write_pan(
  self : ScoreWriter,
  places : PlaceTable,
  side : Int32,
  at : Int32,
) -> Int32 raise SongProblem {
  if places.pans[side] == 0 {
    let op = self.reserve(5, at)
    self.words[op] = @build.TAG_CONTROL
    // One edge, which only a query follows.
    self.words[op + 1] = 1
    self.words[op + 2] = 3
    let pan = (2 * side - 1).to_double()
    self.write_int64(pan.reinterpret_as_int64(), at)
    let key = self.reserve(1, at)
    self.words[key] = @control.Control::Pan.encode()
    places.pans[side] = op
  }
  places.pans[side]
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
  /// What the effects in it stand in, as `PlaceTable` numbers it, or 0 without any.
  context : Int32
  /// The effect that it goes into, or -1.
  into : Int32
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
  places~ : PlaceTable,
  section~ : Int32,
) -> Unit raise SongProblem {
  let pending : Array[RouteVisit] = [
    {
      node: root.buses,
      destination,
      clock: 0,
      depth: 0,
      bindings: 0,
      fixed_pan: false,
      fixed_slice: false,
      context: if root.has_effect {
        places.enter(section)
      } else {
        0
      },
      into: -1,
    },
  ]
  let seen : Map[(Int32, Int32, Int32, Bool, Bool, Int32), Int32] = Map([])
  while pending.pop() is Some(visit) {
    let {
      node,
      destination,
      clock,
      bindings,
      fixed_pan,
      fixed_slice,
      depth,
      context,
      into,
    } = visit
    // Depth-first order finishes a destination before a sibling can reuse it:
    // every child instruction precedes its parent, so no ancestor can match.
    if node
      is (Bind(op, _, _)
      | Mapped(op, _)
      | Layers(op, _, _)
      | Sliced(op, _)
      | Gated(op, _, _)
      | Stereo(op, _, _)) {
      // What it goes into is in the bindings.
      let state = (op, clock, bindings, fixed_pan, fixed_slice, context)
      if seen.get(state) is Some(previous) {
        self.words[destination] = self.words[previous]
        continue
      }
      seen[state] = destination
    }
    // Map instructions are shared with event dispatch. A negative every
    // offset selects the plain branch; a positive one selects the changed one.
    fn mapped(op : Int32) -> Int32 raise SongProblem {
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
        if (fixed_pan && key is Common(Pan)) ||
          (fixed_slice && key is Common(Begin | End)) {
          pending.push({ ..visit, node: child, })
          continue
        }
        let link = self.reserve(3, at)
        self.words[link] = bindings
        self.words[link + 1] = op
        self.words[link + 2] = clock
        pending.push({ ..visit, node: child, bindings: link, })
      }
      Placed(atom, call, readers, child) => {
        let number = places.number(atom, call, readers, context, into)
        let link = self.reserve(3, at)
        self.words[link] = bindings
        self.words[link + 1] = @build.encode_place(number)
        self.words[link + 2] = clock
        places.add_way(self.words, number, link)
        pending.push({
          ..visit,
          node: child.buses,
          bindings: link,
          context: if child.has_effect {
            context
          } else {
            0
          },
          into: number,
          // What a `.jux` around the effect pans is the effect.
          fixed_pan: false,
        })
      }
      Layers(_, children, stack) => {
        let table = self.reserve(children.length(), at)
        self.words[destination] = table
        for i, child in children {
          let context = match stack {
            _ if !child.has_effect => 0
            Some(stack) => places.side(context, Branch(stack, i))
            None => context
          }
          pending.push({
            ..visit,
            node: child.buses,
            destination: table + i,
            context,
          })
        }
      }
      Gated(_, plain, changed) | Stereo(_, plain, changed) => {
        let table = self.reserve(2, at)
        self.words[destination] = table
        let has_effect = plain.has_effect() || changed.has_effect()
        for i, child in [plain, changed] {
          let mut bindings = bindings
          let mut context = context
          if node is Stereo(op, _, _) && has_effect {
            let link = self.reserve(3, at)
            self.words[link] = bindings
            self.words[link + 1] = self.write_pan(places, i, at)
            self.words[link + 2] = clock
            bindings = link
            if child.has_effect() {
              context = places.side(context, Ear(op, i))
            }
          }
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
            bindings,
            context,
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
