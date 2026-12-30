///|
/// How the routes of a pattern are written: all that controls its notes. Only expression
/// transforms add to it. Notation inside a literal or a provider never does.
priv enum RoutePlan {
  /// Nothing controls them.
  Plain
  Controlled(Int32, @score.ScoreControl, RoutePlan)
  Retimed(Int32, RoutePlan)
  /// With the stack that it is, if each side has effects of its own.
  Layers(Int32, Array[WrittenNode], ExprId?)
  Alternating(Int32, RoutePlan, RoutePlan)
  Stereo(Int32, RoutePlan, RoutePlan)
  Sliced(Int32, RoutePlan)
  /// All that is in it goes through an effect. The array has what reads each value in its
  /// brackets.
  ThroughEffect(
    @identity.SourceAtomId,
    EffectCall[GivenValue],
    ReadOnlyArray[Int32],
    WrittenNode,
  )
}

///|
fn RoutePlan::has_effect(self : RoutePlan) -> Bool {
  match self {
    Plain => false
    ThroughEffect(_) => true
    Layers(_, children, _) => children.any(child => child.has_effect)
    Controlled(_, _, child) | Retimed(_, child) | Sliced(_, child) =>
      child.has_effect()
    Alternating(_, a, b) | Stereo(_, a, b) => a.has_effect() || b.has_effect()
  }
}

///|
fn Instruction::route_plan(self : Instruction, offset : Int32) -> RoutePlan {
  match self {
    Control(c, key, _) => Controlled(offset, key, c.routes)
    Stack(children, stack) =>
      if children.any(c => !(c.routes is Plain)) {
        let apart = match stack {
          Some({ id, sides: Apart, }) => Some(id)
          _ => None
        }
        Layers(offset, children, apart)
      } else {
        Plain
      }
    Every(a, b, _) | Jux(a, b) => {
      if a.routes is Plain && b.routes is Plain {
        return Plain
      }
      if self is Every(_, _, _) {
        Alternating(offset, a.routes, b.routes)
      } else {
        Stereo(offset, a.routes, b.routes)
      }
    }
    Fast(c, _)
    | Slow(c, _)
    | Shift(c, _)
    | Rev(c)
    | Iter(c, _)
    | LoopCycle(c, _)
    | Scramble(c, _) =>
      if c.routes is Plain {
        Plain
      } else {
        Retimed(offset, c.routes)
      }
    Slice(c, _, _) =>
      if c.routes is Plain {
        Plain
      } else {
        Sliced(offset, c.routes)
      }
    Ply(c, _)
    | Degrade(c, _, _)
    | Reference(c, _, _)
    | Instruments(c, _)
    | Given(c, _) => c.routes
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
    | Signal(_, _, _) => Plain
  }
}

///|
/// The word of a control that pans to side `side` of a `.jux`.
fn ScoreWriter::write_pan(
  self : ScoreWriter,
  effects : EffectTable,
  side : Int32,
  at : Int32,
) -> Int32 raise SourceProblem {
  if effects.pans[side] == 0 {
    let op = self.reserve(5, at)
    self.words[op] = @build.TAG_CONTROL
    // One edge, which only a query follows.
    self.words[op + 1] = 1
    self.words[op + 2] = 3
    let pan = (2 * side - 1).to_double()
    self.pair(pan.reinterpret_as_int64(), at)
    let key = self.reserve(1, at)
    self.words[key] = @control.Control::Pan.encode()
    effects.pans[side] = op
  }
  effects.pans[side]
}

///|
priv struct RouteVisit {
  plan : RoutePlan
  destination : Int32
  clock : Int32
  depth : Int32
  /// The step around it, or 0.
  outer_step : Int32
  fixed_pan : Bool
  fixed_slice : Bool
  /// What the effects in it stand in, as `EffectTable` numbers it, or 0 without any.
  context : Int32
  /// The effect that it plays into, or `None` for the mix.
  plays_into : Int32?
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
  effects~ : EffectTable,
  section~ : Int32,
) -> Unit raise SourceProblem {
  let pending : Array[RouteVisit] = [
    {
      plan: root.routes,
      destination,
      clock: 0,
      depth: 0,
      outer_step: 0,
      fixed_pan: false,
      fixed_slice: false,
      context: if root.has_effect {
        effects.enter(section)
      } else {
        0
      },
      plays_into: None,
    },
  ]
  let seen : Map[(Int32, Int32, Int32, Bool, Bool, Int32), Int32] = Map([])
  while pending.pop() is Some(visit) {
    let {
      plan,
      destination,
      clock,
      outer_step,
      fixed_pan,
      fixed_slice,
      depth,
      context,
      plays_into,
    } = visit
    // Depth-first order finishes a destination before a sibling can reuse it:
    // every child instruction precedes its parent, so no ancestor can match.
    if plan
      is (Controlled(op, _, _)
      | Retimed(op, _)
      | Layers(op, _, _)
      | Sliced(op, _)
      | Alternating(op, _, _)
      | Stereo(op, _, _)) {
      // What it plays into is in the steps around it.
      let state = (op, clock, outer_step, fixed_pan, fixed_slice, context)
      if seen.get(state) is Some(previous) {
        self.words[destination] = self.words[previous]
        continue
      }
      seen[state] = destination
    }
    // Map instructions are shared with event dispatch. A negative every
    // offset selects the plain branch; a positive one selects the changed one.
    fn retimed(op : Int32) -> Int32 raise SourceProblem {
      guard depth < PLAYBACK_DEPTH_LIMIT else {
        raise OverLimit(Nesting(PLAYBACK_DEPTH_LIMIT))
      }
      let step = self.reserve(2, at)
      self.words[step] = clock
      self.words[step + 1] = op
      step
    }
    match plan {
      Plain => self.words[destination] = -outer_step
      Sliced(_, child) =>
        pending.push({ ..visit, plan: child, fixed_slice: true, })
      Retimed(op, child) =>
        pending.push({
          ..visit,
          plan: child,
          clock: retimed(op),
          depth: depth + 1,
        })
      Controlled(op, key, child) => {
        if (fixed_pan && key is Common(Pan)) ||
          (fixed_slice && key is Common(Begin | End)) {
          pending.push({ ..visit, plan: child, })
          continue
        }
        let step = self.reserve(3, at)
        self.words[step] = outer_step
        self.words[step + 1] = op
        self.words[step + 2] = clock
        pending.push({ ..visit, plan: child, outer_step: step, })
      }
      ThroughEffect(atom, call, readers, child) => {
        let number = effects.number(atom, call, readers, context, plays_into)
        let step = self.reserve(3, at)
        self.words[step] = outer_step
        self.words[step + 1] = @build.effect_word(number)
        self.words[step + 2] = clock
        effects.add_mark(self.words, number, step)
        pending.push({
          ..visit,
          plan: child.routes,
          outer_step: step,
          context: if child.has_effect {
            context
          } else {
            0
          },
          plays_into: Some(number),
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
            Some(stack) => effects.side(context, Branch(stack, i))
            None => context
          }
          pending.push({
            ..visit,
            plan: child.routes,
            destination: table + i,
            context,
          })
        }
      }
      Alternating(_, plain, changed) | Stereo(_, plain, changed) => {
        let table = self.reserve(2, at)
        self.words[destination] = table
        let has_effect = plain.has_effect() || changed.has_effect()
        for i, child in [plain, changed] {
          let mut outer_step = outer_step
          let mut context = context
          if plan is Stereo(op, _, _) && has_effect {
            let step = self.reserve(3, at)
            self.words[step] = outer_step
            self.words[step + 1] = self.write_pan(effects, i, at)
            self.words[step + 2] = clock
            outer_step = step
            if child.has_effect() {
              context = effects.side(context, Ear(op, i))
            }
          }
          let path = if plan is Alternating(op, _, _) && !(child is Plain) {
            retimed(if i == 0 { -op } else { op })
          } else {
            clock
          }
          pending.push({
            ..visit,
            plan: child,
            destination: table + i,
            clock: path,
            outer_step,
            context,
            depth: if path == clock {
              depth
            } else {
              depth + 1
            },
            fixed_pan: fixed_pan || plan is Stereo(_, _, _),
          })
        }
      }
    }
  }
}
