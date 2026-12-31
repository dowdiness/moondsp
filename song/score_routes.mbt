///|
/// How the routes of a pattern are written: all that controls its notes. Only expression
/// transforms add to it. Notation inside a literal or a provider never does.
priv enum RoutePlan {
  /// Nothing controls them.
  Plain
  Controlled(@layout.Node, @score.ScoreControl, RoutePlan)
  Retimed(@layout.Node, RoutePlan)
  /// With the stack that it is, if each side has effects of its own.
  Layers(@layout.Node, Array[WrittenNode], Int32?)
  Alternating(@layout.Node, RoutePlan, RoutePlan)
  Stereo(@layout.Node, RoutePlan, RoutePlan)
  Sliced(@layout.Node, RoutePlan)
  /// All that is in it goes through an effect. The array has what reads each value in its
  /// brackets.
  ThroughEffect(
    @identity.SourceAtomId,
    EffectCall,
    ReadOnlyArray[Int32?],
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
fn Instruction::route_plan(
  self : Instruction,
  node : @layout.Node,
) -> RoutePlan {
  match self {
    Control(c, key, _) => Controlled(node, key, c.routes)
    Stack(children, stack) =>
      if children.any(c => !(c.routes is Plain)) {
        let apart = match stack {
          Some({ id, sides: Apart, }) => Some(id)
          _ => None
        }
        Layers(node, children, apart)
      } else {
        Plain
      }
    Every(a, b, _) =>
      if a.routes is Plain && b.routes is Plain {
        Plain
      } else {
        Alternating(node, a.routes, b.routes)
      }
    Jux(a, b) => Stereo(node, a.routes, b.routes)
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
        Retimed(node, c.routes)
      }
    Slice(c, _, _) =>
      if c.routes is Plain {
        Plain
      } else {
        Sliced(node, c.routes)
      }
    Ply(c, _)
    | Struct(c, _)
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
    | Pulse(_)
    | Signal(_, _, _) => Plain
  }
}

///|
/// The control that pans to side `side` of a `.jux`.
fn ScoreWriter::write_pan(
  self : ScoreWriter,
  side : Int32,
  at : Int32,
) -> @layout.Node raise SongProblem {
  if self.pans[side] is Some(pan) {
    return pan
  }
  // Its one child is no node, as only a query follows it.
  let pan : @layout.NodeRecord = Control(
    @layout.Node(0),
    setting=Fixed((2 * side - 1).to_double()),
    keys=One(@control.Control::Pan.encode()),
  )
  let node = @layout.Node(self.append(pan.to_words(), at))
  self.pans[side] = Some(node)
  node
}

///|
priv struct RouteVisit {
  plan : RoutePlan
  destination : Int32
  clock : @layout.ClockStep
  depth : Int32
  /// The step around it.
  outer_step : @layout.RouteStep
  fixed_slice : Bool
  /// What the effects in it stand in, as `EffectTable` numbers it, or `None` without any.
  context : Int32?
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
) -> Unit raise SongProblem {
  let pending : Array[RouteVisit] = [
    {
      plan: root.routes,
      destination,
      clock: @layout.no_clock,
      depth: 0,
      outer_step: @layout.no_step,
      fixed_slice: false,
      context: if root.has_effect {
        Some(effects.enter(section))
      } else {
        None
      },
      plays_into: None,
    },
  ]
  let seen : Map[
    (@layout.Node, @layout.ClockStep, @layout.RouteStep, Bool, Int32?),
    Int32,
  ] = Map([])
  while pending.pop() is Some(visit) {
    let {
      plan,
      destination,
      clock,
      outer_step,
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
      let state = (op, clock, outer_step, fixed_slice, context)
      if seen.get(state) is Some(previous) {
        self.words[destination] = self.words[previous]
        continue
      }
      seen[state] = destination
    }
    fn retimed(
      by : @layout.ClockStands,
    ) -> @layout.ClockStep raise SongProblem {
      guard depth < PLAYBACK_DEPTH_LIMIT else {
        raise OverLimit(Nesting(PLAYBACK_DEPTH_LIMIT))
      }
      ClockStep(self.append(@layout.clock_words(by, outward=clock), at))
    }
    fn stands(
      what : @layout.StepStands,
    ) -> @layout.RouteStep raise SongProblem {
      let step : @layout.StepRecord = {
        outward: outer_step,
        stands: what,
        clock,
      }
      RouteStep(self.append(step.to_words(), at))
    }
    fn table(count : Int32) -> @layout.Route raise SongProblem {
      let table = @layout.Route::table(self.reserve(count, at))
      self.words[destination] = table.0
      table
    }
    match plan {
      Plain => self.words[destination] = @layout.Route::chain(outer_step).0
      Sliced(_, child) =>
        pending.push({ ..visit, plan: child, fixed_slice: true, })
      Retimed(op, child) =>
        pending.push({
          ..visit,
          plan: child,
          clock: retimed(Operation(op)),
          depth: depth + 1,
        })
      Controlled(op, key, child) => {
        if fixed_slice && key is Common(Begin | End) {
          pending.push({ ..visit, plan: child, })
          continue
        }
        if plays_into is Some(effect) {
          effects.add_control(effect, key)
        }
        pending.push({ ..visit, plan: child, outer_step: stands(Control(op)), })
      }
      ThroughEffect(atom, call, readers, child) => {
        let number = effects.number(atom, call, readers, context, plays_into)
        let step = stands(Effect(number))
        effects.add_mark(self.image(), number, step)
        pending.push({
          ..visit,
          plan: child.routes,
          outer_step: step,
          context: if child.has_effect {
            context
          } else {
            None
          },
          plays_into: Some(number),
        })
      }
      Layers(_, children, stack) => {
        let table = table(children.length())
        for i, child in children {
          let context = match stack {
            _ if !child.has_effect => None
            Some(stack) => Some(effects.side(context, Branch(stack, i)))
            None => context
          }
          pending.push({
            ..visit,
            plan: child.routes,
            destination: table.branch_slot(i),
            context,
          })
        }
      }
      Alternating(_, plain, changed) | Stereo(_, plain, changed) => {
        let table = table(2)
        for i, child in [plain, changed] {
          let mut outer_step = outer_step
          let mut context = context
          if plan is Stereo(op, _, _) {
            outer_step = stands(Control(self.write_pan(i, at)))
            if child.has_effect() {
              context = Some(effects.side(context, Ear(op, i)))
            }
          }
          let path = if plan is Alternating(op, _, _) && !(child is Plain) {
            retimed(if i == 0 { PlainBranch(op) } else { Operation(op) })
          } else {
            clock
          }
          pending.push({
            ..visit,
            plan: child,
            destination: table.branch_slot(i),
            clock: path,
            outer_step,
            context,
            depth: if path == clock {
              depth
            } else {
              depth + 1
            },
          })
        }
      }
    }
  }
}
