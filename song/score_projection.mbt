///|
/// Counts nodes on the selected path, not the calls inside a query kernel.
const PROJECTION_DEPTH_LIMIT : Int32 = 64

///|
priv enum MemberShape {
  Empty
  Uniform(Int32)
  Mixed(Int32)
}

///|
fn MemberShape::count(self : MemberShape) -> Int32 {
  match self {
    Empty => 0
    Uniform(n) | Mixed(n) => n
  }
}

///|
/// A sequence needs its operand's whole period even when the operand has
/// multiple members. Only Uniform proves every member has that period.
priv struct MemberSummary {
  whole : @time.Rational?
  shape : MemberShape
  height : Int32
}

///|
let one_cycle : @time.Rational = @time.Rational(1L, 1L)

///|
let silent_summary : MemberSummary = {
  whole: Some(one_cycle),
  shape: Empty,
  height: 0,
}

///|
let unit_summary : MemberSummary = {
  whole: Some(one_cycle),
  shape: Uniform(1),
  height: 1,
}

///|
priv enum ClockMap {
  Scale(@pattern.TimeScale)
  WholeCycles(Int32)
  FixedCycles(Int32)
}

///|
fn ClockMap::apply(
  self : ClockMap,
  period : @time.Rational?,
) -> @time.Rational? {
  match (self, period) {
    (FixedCycles(n), _) => Some(@time.Rational::from_int(n))
    (_, None) => None
    (Scale(rate), Some(p)) =>
      Some(p.div_checked(rate.factor)) catch {
        _ => None
      }
    (WholeCycles(n), Some(p)) =>
      Some(p.lcm(@time.Rational::from_int(n))) catch {
        _ => None
      }
  }
}

///|
fn Instruction::summary(self : Instruction) -> MemberSummary {
  fn common(a : @time.Rational?, b : @time.Rational?) -> @time.Rational? {
    if a == b {
      return a
    }
    a.bind(x => b.bind(y => Some(x.lcm(y)) catch { _ => None }))
  }
  fn slots(nodes : Array[WrittenNode]) -> MemberSummary {
    let whole = nodes.fold(init=Some(one_cycle), (p, child) => {
      common(p, child.summary.whole)
    })
    { ..unit_summary, whole, }
  }
  fn wrap(child : WrittenNode, whole : @time.Rational?) -> MemberSummary {
    let shape = child.summary.shape
    {
      whole,
      shape,
      height: if shape is Empty {
        0
      } else {
        child.summary.height + 1
      },
    }
  }
  match self {
    Silence(_) => silent_summary
    Note(_, _, _) | Voice(_, _) | Number(_, _) | Trigger(_) => unit_summary
    Chord(_, notes, _, _) => { ..unit_summary, shape: Uniform(notes.length()), }
    Signal(_, signal, _) =>
      { ..unit_summary, whole: Some(signal.rate.inverse().factor), }
    Stack(nodes, _) => {
      let mut result = silent_summary
      for node in nodes {
        let child = node.summary
        if child.shape is Empty {
          continue
        }
        let count = (result.shape.count() + child.shape.count()).min(
          @build.MEMBER_LIMIT + 1,
        )
        let first = result.shape is Empty
        let shape = if !(result.shape is Mixed(_)) &&
          child.shape is Uniform(_) &&
          (first || result.whole == child.whole) {
          Uniform(count)
        } else {
          Mixed(count)
        }
        result = {
          shape,
          height: result.height.max(child.height + 1),
          whole: if first {
            child.whole
          } else {
            common(result.whole, child.whole)
          },
        }
      }
      result
    }
    Frame(c, _)
    | Reference(c, _, _)
    | Instruments(c, _)
    | Control(c, _, _)
    | Given(c, _)
    | Ply(c, _)
    | Shift(c, _)
    | Degrade(c, _, _) => wrap(c, c.summary.whole)
    Fast(c, rate) => wrap(c, ClockMap::Scale(rate).apply(c.summary.whole))
    Slow(c, rate) =>
      wrap(c, ClockMap::Scale(rate.inverse()).apply(c.summary.whole))
    Iter(c, n) => wrap(c, ClockMap::WholeCycles(n.count).apply(c.summary.whole))
    LoopCycle(c, span) =>
      wrap(c, ClockMap::FixedCycles(span.cycles.count).apply(c.summary.whole))
    Scramble(c, _) => wrap(c, ClockMap::WholeCycles(1).apply(c.summary.whole))
    Rev(c) =>
      if c.summary.shape is Empty {
        c.summary
      } else {
        wrap(c, ClockMap::WholeCycles(1).apply(c.summary.whole))
      }
    Sequence(nodes) => slots(nodes)
    Weighted(weighted) => slots(weighted.members())
    Turns({ parts, cycles, lap, }) => {
      let mut laps = Some(one_cycle)
      for i, part in parts {
        let turns = ClockMap::Scale(@pattern.TimeScale::whole(cycles[i]))
        laps = common(laps, turns.apply(part.summary.whole))
      }
      let slowed = ClockMap::Scale(@pattern.TimeScale::whole(lap).inverse())
      { ..unit_summary, whole: slowed.apply(laps), }
    }
    Euclid(c, _) =>
      {
        ..unit_summary,
        whole: ClockMap::WholeCycles(1).apply(c.summary.whole),
      }
    Every(base, changed, _) | Jux(base, changed) =>
      if base.summary.shape is Empty && changed.summary.shape is Empty {
        base.summary
      } else {
        { ..unit_summary, whole: base.summary.whole, }
      }
    Retrigger(base, provider, _) =>
      if base.summary.shape is Empty || provider.summary.shape is Empty {
        silent_summary
      } else {
        { ..unit_summary, whole: provider.summary.whole, }
      }
  }
}

///|
priv enum MaterialPlacement {
  Loop(MusicGraph)
  Section
}

///|
/// Count every placement before following any shared path. One map per
/// path node bounds extra period operations by member count × path height.
fn check_projection_node(
  node : WrittenNode,
  placement_depth : Int32,
  at : Int32,
  remaining : Ref[Int32],
) -> Unit raise SongProblem {
  let summary = node.summary
  let count = summary.shape.count()
  guard count <= remaining.val else {
    raise OverLimit(Exhausted(CompiledSize, at))
  }
  guard summary.height + placement_depth <= PROJECTION_DEPTH_LIMIT else {
    raise OverLimit(Nesting(PROJECTION_DEPTH_LIMIT))
  }
  remaining.val -= count
}

///|
fn WrittenScore::check_projection_size(
  self : WrittenScore,
) -> Unit raise SongProblem {
  let remaining = Ref(@build.MEMBER_LIMIT)
  match self.body {
    Loop(root, at) => check_projection_node(root, 0, at, remaining)
    Arrangement(arrangement) =>
      for part in arrangement.parts {
        let section = arrangement.sections[part.section_index]
        check_projection_node(section.root, 1, section.at, remaining)
      }
  }
}

///|
priv enum MemberClock {
  Once
  Repeats(@time.Rational)
}

///|
/// Attribution origin recorded when projection emits a member, avoiding
/// post-hoc reconstruction from the compiled word image on refusal paths.
priv enum MemberOrigin {
  Definition(Int64)
  /// Branch, from 1, of a stack, with the expression that is written as.
  StackBranch(Int32?, Int32)
  Anonymous
}

///|
/// Write a pattern with its members and its route.
fn ScoreWriter::write_material(
  self : ScoreWriter,
  root : WrittenNode,
  placement : MaterialPlacement,
  at : Int32,
  entry_period_exceeded~ : Ref[Bool],
  effects~ : EffectTable,
  section~ : Int32 = 0,
) -> (@layout.PatternTable, ReadOnlyArray[MemberOrigin]) raise SongProblem {
  let count = root.summary.shape.count()
  let is_song = placement is Section
  let table = @layout.PatternTable(
    self.append(@layout.pattern_words(root.node, members=count, is_song~), at),
  )
  let mut written = 0
  let keys : Array[@layout.MemberKey] = []
  let anchors : Array[(Int32, WrittenNode)] = []
  let choices : Array[Int32] = []
  let path : Array[WrittenNode] = []
  let maps : Array[ClockMap] = []
  let origins : Array[MemberOrigin] = []
  fn clock(summary : MemberSummary) -> MemberClock {
    let mut period = summary.whole
    for i = maps.length() - 1; i >= 0; i = i - 1 {
      period = maps[i].apply(period)
    }
    match period {
      Some(p) => Repeats(p)
      None => Once
    }
  }
  fn emit(
    value : MemberClock,
    node : WrittenNode,
    index : Int32,
    binding : (WrittenNode, Int32)?,
    origin : MemberOrigin,
  ) -> Unit raise SongProblem {
    let (anchor, ordinal) = match binding {
      None => (node, index)
      Some((reference, first)) => (reference, written - first)
    }
    origins.push(origin)
    let row = match placement {
      Section => self.append(choices, at)
      Loop(music) => {
        let period = match value {
          Repeats(p) => {
            if p > @time.Rational(@pattern.MAX_PERIOD, 1L) {
              entry_period_exceeded.val = true
            }
            p
          }
          Once => {
            entry_period_exceeded.val = true
            one_cycle
          }
        }
        let row = @layout.MemberRow(
          self.append(
            @layout.member_words(
              period=fraction(period),
              number=ordinal,
              layers=choices,
            ),
            at,
          ),
        )
        if ordinal == 0 {
          anchors.push((keys.length(), anchor))
        }
        keys.push(row.key())
        music.members.push(
          (row.group_slot(), music.project(self.image(), node, index, path)),
        )
        row.0
      }
    }
    self.words[table.member_slot(written)] = row
    written += 1
  }
  fn walk(
    node : WrittenNode,
    shared : MemberClock?,
    binding : (WrittenNode, Int32)?,
    origin : MemberOrigin,
  ) -> Unit raise SongProblem {
    let timing = match (shared, node.summary.shape) {
      (_, Empty) => return
      (None, Uniform(_)) => Some(clock(node.summary))
      _ => shared
    }
    fn through(child : WrittenNode, map : ClockMap?) -> Unit raise SongProblem {
      path.push(node)
      if timing is None && map is Some(m) {
        maps.push(m)
      }
      walk(child, timing, binding, origin)
      if timing is None && map is Some(_) {
        ignore(maps.pop())
      }
      ignore(path.pop())
    }
    match node.op {
      Stack(children, stack) =>
        for i, child in children {
          if child.summary.shape is Empty {
            continue
          }
          let branch_origin = match origin {
            Anonymous =>
              MemberOrigin::StackBranch(stack.map(stack => stack.id), i + 1)
            _ => origin
          }
          choices.push(i)
          walk(child, timing, binding, branch_origin)
          ignore(choices.pop())
        }
      Chord(_, notes, _, _) =>
        for i in 0..<notes.length() {
          choices.push(i)
          emit(timing.unwrap(), node, i, binding, origin)
          ignore(choices.pop())
        }
      Fast(child, rate) => through(child, Some(Scale(rate)))
      Slow(child, rate) => through(child, Some(Scale(rate.inverse())))
      Rev(child) => through(child, Some(WholeCycles(1)))
      Iter(child, n) => through(child, Some(WholeCycles(n.count)))
      LoopCycle(child, span) =>
        through(child, Some(FixedCycles(span.cycles.count)))
      Scramble(child, _) => through(child, Some(WholeCycles(1)))
      Reference(c, edge, _) => {
        let ref_origin = match origin {
          Definition(_) => origin
          _ => Definition(edge.definition.serial)
        }
        walk(
          c,
          timing,
          match binding {
            None => Some((node, written))
            Some(_) => binding
          },
          ref_origin,
        )
      }
      Frame(c, _) => walk(c, timing, binding, origin)
      Instruments(c, _)
      | Ply(c, _)
      | Shift(c, _)
      | Control(c, _, _)
      | Given(c, _)
      | Degrade(c, _, _) => through(c, None)
      Silence(_) => return
      Note(_, _, _)
      | Voice(_, _)
      | Number(_, _)
      | Trigger(_)
      | Signal(_, _, _)
      | Sequence(_)
      | Weighted(_)
      | Turns(_)
      | Euclid(_, _)
      | Every(_, _, _)
      | Jux(_, _)
      | Retrigger(_, _, _) => emit(timing.unwrap(), node, 0, binding, origin)
    }
  }
  walk(
    root,
    if placement is Section {
      Some(Once)
    } else {
      None
    },
    None,
    Anonymous,
  )
  // Write each anchor's address once and sort loop members by key,
  // preserving appearance order within equal-key blocks for matching.
  for (first, anchor) in anchors {
    let address = self.write_address(anchor, at)
    for i in first..<(first + anchor.summary.shape.count()) {
      self.words[keys[i].0] = address.0
    }
  }
  let order = Array::makei(keys.length(), i => i)
  order.sort_by((a, b) => {
    let image = self.image()
    let cmp = compare_member_keys(image, keys[a], image, keys[b])
    if cmp != 0 {
      cmp
    } else {
      a.compare(b)
    }
  })
  for i, row in order {
    self.words[table.order_slot(count) + i] = row
  }
  self.write_routes(
    root,
    table.route_slot(count, is_song~),
    at,
    effects~,
    section~,
  )
  (table, ReadOnlyArray::from_array(origins))
}
