///|
const SLOT_MEMBER_LIMIT : Int32 = @build.MEMBER_LIMIT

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
}

///|
fn ClockMap::apply(
  self : ClockMap,
  period : @time.Rational?,
) -> @time.Rational? {
  period.bind(p => {
    match self {
      Scale(rate) => p.checked_div(rate.factor())
      WholeCycles(n) => p.lcm(@time.Rational::from_int(n))
    }
  })
}

///|
fn Instruction::summary(self : Instruction) -> MemberSummary {
  fn common(a : @time.Rational?, b : @time.Rational?) -> @time.Rational? {
    if a == b {
      return a
    }
    a.bind(x => b.bind(y => x.lcm(y)))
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
    Hit(_, _, _)
    | Sample(_, _, _)
    | Note(_, _, _)
    | Voice(_, _)
    | Number(_, _, _)
    | SliceIndex(_, _, _) => unit_summary
    Chord(notes, _, _) => { ..unit_summary, shape: Uniform(notes.length()), }
    Signal(_, signal, _, _) =>
      { ..unit_summary, whole: Some(signal.rate.inverse().factor()), }
    Stack(nodes) => {
      let mut result = silent_summary
      for node in nodes {
        let child = node.summary
        if child.shape is Empty {
          continue
        }
        let count = (result.shape.count() + child.shape.count()).min(
          SLOT_MEMBER_LIMIT + 1,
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
    | Scalar(c, _, _)
    | Control(c, _, _)
    | Ply(c, _)
    | Degrade(c, _, _) => wrap(c, c.summary.whole)
    Fast(c, rate) => wrap(c, ClockMap::Scale(rate).apply(c.summary.whole))
    Slow(c, rate) =>
      wrap(c, ClockMap::Scale(rate.inverse()).apply(c.summary.whole))
    Iter(c, n) =>
      wrap(c, ClockMap::WholeCycles(n.count()).apply(c.summary.whole))
    Rev(c) =>
      if c.summary.shape is Empty {
        c.summary
      } else {
        wrap(c, ClockMap::WholeCycles(1).apply(c.summary.whole))
      }
    Sequence(nodes) => slots(nodes)
    Weighted(weighted) => slots(weighted.members())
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
    Slice(base, provider, _) =>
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
) -> Unit raise SourceProblem {
  let summary = node.summary
  let count = summary.shape.count()
  guard count <= remaining.val else { raise OverLimit(ScoreCapacity(at)) }
  guard summary.height + placement_depth <= PROJECTION_DEPTH_LIMIT else {
    raise OverLimit(Nesting(PROJECTION_DEPTH_LIMIT))
  }
  remaining.val -= count
}

///|
fn WrittenScore::check_projection_size(
  self : WrittenScore,
) -> Unit raise SourceProblem {
  let remaining = Ref(SLOT_MEMBER_LIMIT)
  match self.body {
    Loop(root, at) => check_projection_node(root, 0, at, remaining)
    Arrangement(arrangement) =>
      for part in arrangement.occurrences {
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
  StackBranch(Int32)
  Anonymous
}

///|
/// The root and count precede count+1 offsets. Each adjacent pair delimits
/// a clock, address offset, ordinal, content group and ordered choices. Unary
/// operations stay on the shared path and consume no choice words.
fn ScoreWriter::write_material(
  self : ScoreWriter,
  root : WrittenNode,
  placement : MaterialPlacement,
  at : Int32,
  live~ : Bool = true,
) -> (Int32, ReadOnlyArray[MemberOrigin]) raise SourceProblem {
  let count = root.summary.shape.count()
  let start = self.reserve(
    4 + count + (if placement is Section { 0 } else { count }),
    at,
  )
  self.words[start] = root.offset
  self.words[start + 1] = count
  let mut cursor = start + 2
  let keys : Array[Int32] = []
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
  ) -> Unit raise SourceProblem {
    let (anchor, ordinal) = match binding {
      None => (node, index)
      Some((reference, first)) => (reference, cursor - first)
    }
    origins.push(origin)
    self.words[cursor] = self.used
    cursor += 1
    if placement is Loop(music) {
      let period = if live {
        guard value is Repeats(p) &&
          p <= @time.Rational(@pattern.MAX_PERIOD, 1L) else {
          raise OverLimit(EntryPeriod)
        }
        p
      } else {
        match value {
          Repeats(p) => p
          Once => one_cycle
        }
      }
      self.rational(period, at)
      let key = self.reserve(3, at)
      if ordinal == 0 {
        anchors.push((keys.length(), anchor))
      }
      keys.push(key)
      self.words[key + 1] = ordinal
      music.members.push(
        (key + 2, music.project(self.words, node, index, path)),
      )
    }
    let first = self.reserve(choices.length(), at)
    for i, choice in choices {
      self.words[first + i] = choice
    }
  }
  fn walk(
    node : WrittenNode,
    shared : MemberClock?,
    binding : (WrittenNode, Int32)?,
    origin : MemberOrigin,
  ) -> Unit raise SourceProblem {
    let timing = match (shared, node.summary.shape) {
      (_, Empty) => return
      (None, Uniform(_)) => Some(clock(node.summary))
      _ => shared
    }
    fn through(
      child : WrittenNode,
      map : ClockMap?,
    ) -> Unit raise SourceProblem {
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
      Stack(children) =>
        for i, child in children {
          if child.summary.shape is Empty {
            continue
          }
          let branch_origin = match origin {
            Anonymous => MemberOrigin::StackBranch(i + 1)
            _ => origin
          }
          choices.push(i)
          walk(child, timing, binding, branch_origin)
          ignore(choices.pop())
        }
      Chord(notes, _, _) =>
        for i in 0..<notes.length() {
          choices.push(i)
          emit(timing.unwrap(), node, i, binding, origin)
          ignore(choices.pop())
        }
      Fast(child, rate) => through(child, Some(Scale(rate)))
      Slow(child, rate) => through(child, Some(Scale(rate.inverse())))
      Rev(child) => through(child, Some(WholeCycles(1)))
      Iter(child, n) => through(child, Some(WholeCycles(n.count())))
      Reference(c, edge, _) => {
        let ref_origin = match origin {
          Definition(_) => origin
          _ => Definition(edge.definition.serial())
        }
        walk(
          c,
          timing,
          match binding {
            None => Some((node, cursor))
            Some(_) => binding
          },
          ref_origin,
        )
      }
      Frame(c, _) => walk(c, timing, binding, origin)
      Instruments(c, _)
      | Ply(c, _)
      | Scalar(c, _, _)
      | Control(c, _, _)
      | Degrade(c, _, _) => through(c, None)
      Silence(_) => return
      Hit(_, _, _)
      | Sample(_, _, _)
      | Note(_, _, _)
      | Voice(_, _)
      | Number(_, _, _)
      | SliceIndex(_, _, _)
      | Signal(_, _, _, _)
      | Sequence(_)
      | Weighted(_)
      | Euclid(_, _)
      | Every(_, _, _)
      | Jux(_, _)
      | Slice(_, _, _) => emit(timing.unwrap(), node, 0, binding, origin)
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
  self.words[cursor] = self.used
  // A chord or outer reference contributes one contiguous run. Sort the
  // runs once, leaving their ordinals and the dispatch directory untouched.
  let seen_addresses : Array[(Int32, Int32)] = []
  for (first, anchor) in anchors {
    let address = self.write_address(anchor, at)
    let mut dup = 0
    for j in 0..<seen_addresses.length() {
      let (prev_addr, prev_count) = seen_addresses[j]
      if self.words[prev_addr] == self.words[address] {
        let mut same = true
        for k in 1..<=self.words[address] {
          if self.words[prev_addr + k] != self.words[address + k] {
            same = false
            break
          }
        }
        if same {
          dup = prev_count
          seen_addresses[j] = (prev_addr, prev_count + 1)
          break
        }
      }
    }
    if dup == 0 {
      seen_addresses.push((address, 1))
    }
    for i in first..<(first + anchor.summary.shape.count()) {
      self.words[keys[i]] = address
      if dup > 0 {
        self.words[keys[i] + 1] = self.words[keys[i] + 1] +
          dup * (SLOT_MEMBER_LIMIT + 1)
      }
    }
  }
  anchors.sort_by((a, b) => {
    compare_member_keys(self.words, keys[a.0], self.words, keys[b.0])
  })
  for (first, anchor) in anchors {
    for i in first..<(first + anchor.summary.shape.count()) {
      cursor += 1
      self.words[cursor] = i
    }
  }
  self.write_routes(root, cursor + 1, at)
  (start, ReadOnlyArray::from_array(origins))
}
