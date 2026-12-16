///|
/// Builds a document from `ops`, one constructor per op, so quickcheck can
/// generate and shrink compositions of every node lowering knows.
priv struct CostDocBuilder {
  docs : Array[PatternDoc[ControlMap]]
  mut serial : Int64
}

///|
fn CostDocBuilder::id(self : CostDocBuilder) -> @identity.PatternNodeId {
  self.serial += 1L
  @identity.PatternNodeId::from_string("n\{self.serial}") catch {
    _ => abort("valid node id")
  }
}

///|
fn CostDocBuilder::note(
  self : CostDocBuilder,
  op : Int32,
) -> PatternDoc[ControlMap] {
  let id = self.id()
  PatternDoc::control_atom(
    id~,
    source_atom=@identity.SourceAtomId::SourceAtomId(
      @identity.SourceEpoch::SourceEpoch(1L),
      self.serial,
    ) catch {
      _ => abort("valid atom id")
    },
    key=Note,
    value=(op % 12).to_double(),
  )
}

///|
fn CostDocBuilder::pop(
  self : CostDocBuilder,
  op : Int32,
) -> PatternDoc[ControlMap] {
  match self.docs.pop() {
    Some(doc) => doc
    None => self.note(op)
  }
}

///|
let cost_factors : Array[TimeScale] = [
  @time.Rational(2L, 1L),
  @time.Rational(3L, 1L),
  @time.Rational(1L, 2L),
  @time.Rational(1L, 3L),
  @time.Rational(3L, 2L),
  @time.Rational(2L, 3L),
  @time.Rational(5L, 4L),
  @time.Rational(4L, 1L),
].map(factor => try! TimeScale(factor))

///|
fn cost_transform(op : Int32) -> TimeTransform {
  match op % 3 {
    0 => Fast(cost_factors[op / 3 % cost_factors.length()])
    1 => Slow(cost_factors[op / 3 % cost_factors.length()])
    _ => Reverse
  }
}

///|
fn CostDocBuilder::apply(self : CostDocBuilder, raw : Int32) -> Unit raise {
  let op = raw.abs() / 21
  let docs = self.docs
  let doc = match raw.abs() % 21 {
    0 | 1 => self.note(op)
    2 => PatternDoc::silence(id=self.id())
    3 => {
      let count = op % 3 + 2
      let members = Array::makei(count, _ => self.pop(op)).rev()
      PatternDoc::sequence(id=self.id(), docs=members)
    }
    4 => {
      let members = [self.pop(op), self.pop(op)]
      PatternDoc::sequence_weighted(
        id=self.id(),
        slots=WeightedSlots([
          (members[0], op % 4 + 1),
          (members[1], op / 4 % 3 + 1),
        ]),
      )
    }
    5 => PatternDoc::stack(id=self.id(), docs=[self.pop(op), self.pop(op)])
    6 =>
      self
      .pop(op)
      .fast(id=self.id(), factor=cost_factors[op % cost_factors.length()])
    7 =>
      self
      .pop(op)
      .slow(id=self.id(), factor=cost_factors[op % cost_factors.length()])
    8 => self.pop(op).rev(id=self.id())
    9 => self.pop(op).ply(id=self.id(), count=PlyCount(op % 4 + 1))
    18 => self.pop(op).iter(id=self.id(), cycles=@time.CycleCount(op % 5 + 1))
    10 => {
      let pulse = self.pop(op)
      pulse.euclid(
        id=self.id(),
        rhythm=EuclidRhythm(
          pulses=op % 5,
          steps=op / 5 % 7 + 1,
          rotation=op / 35,
        ),
      ) catch {
        InvalidEuclidRhythm::_ => PatternDoc::silence(id=self.id())
        err => raise err
      }
    }
    11 =>
      self
      .pop(op)
      .degrade_by(id=self.id(), p=Probability((op % 3).to_double() / 2.0))
    12 => {
      let base = self.pop(op)
      let transformed = match cost_transform(op / 3) {
        Fast(factor) => base.fast(id=self.id(), factor~)
        Slow(factor) => base.slow(id=self.id(), factor~)
        Reverse => base.rev(id=self.id())
      }
      base.every(id=self.id(), n=@time.CycleCount(op % 3 + 1), transformed~)
    }
    13 => {
      let base = self.pop(op)
      let transformed = match cost_transform(op) {
        Fast(factor) => base.fast(id=self.id(), factor~)
        Slow(factor) => base.slow(id=self.id(), factor~)
        Reverse => base.rev(id=self.id())
      }
      base.jux(id=self.id(), transformed~)
    }
    14 =>
      self
      .pop(op)
      .filter_map(id=self.id(), f=value => {
        if op % 2 == 0 || value.get(Note) != Some(0.0) {
          Some(value)
        } else {
          None
        }
      })
    15 => {
      let left = self.pop(op)
      let right = if op % 2 == 0 {
        PatternDoc::continuous(
          id=self.id(),
          key=Gain,
          f=(t, _) => t,
          signature="ramp",
        )
      } else {
        PatternDoc::sequence(id=self.id(), docs=[
          PatternDoc::control_atom(id=self.id(), key=Pan, value=-1.0),
          PatternDoc::control_atom(id=self.id(), key=Pan, value=1.0),
        ])
      }
      PatternDoc::merge_control(id=self.id(), left~, right~)
    }
    16 => {
      let left = self.pop(op)
      let right = self.pop(op)
      PatternDoc::merge_values(id=self.id(), left~, right~, apply=(a, _) => a)
    }
    17 =>
      self
      .pop(op)
      .with_source_frame(
        frame=@identity.SourceFrameId::SourceFrameId(
          @identity.SourceEpoch::SourceEpoch(1L),
          self.serial,
        ),
      )
    _ => {
      // Keep the definition on the stack as well, so documents share it.
      let definition = self.pop(op)
      docs.push(definition)
      let epoch = @identity.SourceEpoch::SourceEpoch(1L)
      PatternDoc::reference_with_binding(
        id=self.id(),
        resolved_reference=ResolvedReference::ResolvedReference(
          definition~,
          definition_id=@identity.DefinitionId::DefinitionId(epoch, self.serial),
          reference=@identity.ReferenceId::ReferenceId(epoch, self.serial),
          binding=@identity.ReferenceBindingId::ReferenceBindingId(
            epoch,
            self.serial,
          ),
        ),
      )
    }
  }
  docs.push(doc)
}

///|
fn cost_doc(ops : Array[Int32]) -> PatternDoc[ControlMap] raise {
  let builder = { docs: [], serial: 0L, }
  // Bounded compositions keep each run quick.
  for raw in ops[:ops.length().min(14)] {
    builder.apply(raw)
  }
  match builder.docs.length() {
    0 => builder.note(0)
    1 => builder.docs[0]
    _ => PatternDoc::stack(id=builder.id(), docs=builder.docs)
  }
}

///|
/// Whether every block query of `doc`, on `pat()` and both per-entry paths,
/// counts no more events, work, nesting and exact-time growth than
/// `query_cost` bounds.
fn query_cost_holds(doc : PatternDoc[ControlMap]) -> Bool raise {
  let untracked = doc.lower()
  let tracked = doc.lower_tracked()
  let paths : Array[(TimeSpan) -> Int32] = [
    arc => untracked.query(arc).length(),
  ]
  for index in 0..<untracked.entry_sourced.length() {
    paths.push(arc => {
      untracked.query_sourced_events_for_entry(index, arc).length()
    })
  }
  for index in 0..<tracked.entry_sourced.length() {
    paths.push(arc => tracked.query_for_entry(index, arc).length())
  }
  for
    width in [
      @time.Rational(1L, 90L),
      @time.Rational(2L, 45L),
      @time.Rational(1L, 3L),
      @time.Rational(1L, 1L),
      @time.Rational(3L, 2L),
    ] {
    let w = width.to_double()
    let anywhere = doc.query_cost(w)
    let from_start = doc.query_cost(w, from_cycle_start=true)
    for
      origin in [
        @time.Rational(0L, 1L),
        @time.Rational(1L, 7L),
        @time.Rational(1000000L, 1L),
      ] {
      let mut start = origin
      while start < origin + @time.Rational(2L, 1L) {
        let arc = TimeSpan(start, start + width)
        let cost = if start.den == 1L { from_start } else { anywhere }
        // The query's times over their common denominator, as every time
        // derived from both ends is, reaching to the end of their cycle.
        let common = arc.begin.den /
          gcd(arc.begin.den, arc.end_.den) *
          arc.end_.den
        let own = ((arc.begin.num.abs() * (common / arc.begin.den)).max(
          arc.end_.num.abs() * (common / arc.end_.den),
        ) +
        common).to_double()
        for path in paths {
          ignore(take_query_work())
          ignore(take_query_reach())
          let events = path(arc)
          let work = take_query_work()
          let (depth, largest) = take_query_reach()
          let growth = largest.to_double() / own
          if events.to_double() > cost.events ||
            work.to_double() > cost.work ||
            depth > cost.depth ||
            growth > cost.magnitude {
            println(
              "over bound at \{arc.begin.num}/\{arc.begin.den} width \{w}: " +
              "events \{events} > \{cost.events} or work \{work} > \{cost.work} " +
              "or depth \{depth} > \{cost.depth} or growth \{growth} > \{cost.magnitude}",
            )
            return false
          }
        }
        start = start + width
      }
    }
  }
  true
}

///|
test "no block query costs more than its document's query cost" {
  @qc.quick_check_fn_error(query_cost_holds_for, max_success=100)
}

///|
fn query_cost_holds_for(ops : Array[Int32]) -> Bool raise {
  query_cost_holds(cost_doc(ops))
}

///|
test "query cost carries call depth and exact-time growth" {
  let b = { docs: [], serial: 0L, }
  let note = b.note(0)
  // The projection, the atom's map, and `pure`.
  assert_eq(note.query_cost(1.0).depth, 3)
  let billion = TimeScale(@time.Rational(1000000000L, 1L))
  let slowed = note
    .slow(id=b.id(), factor=billion)
    .slow(id=b.id(), factor=billion)
  assert_eq(slowed.query_cost(1.0).depth, 7)
  assert_eq(slowed.query_cost(1.0).magnitude, 1.0e18)
  let steps = PatternDoc::sequence(id=b.id(), docs=[
    b.note(1),
    b.note(2),
    b.note(3),
  ]).fast(id=b.id(), factor=TimeScale(@time.Rational(3L, 2L)))
  assert_eq(steps.query_cost(1.0).magnitude, 9.0)
}

///|
test "a definition shared at every level is costed once" {
  let b = { docs: [], serial: 0L, }
  let mut doc = b.note(0)
  for _ in 0..<40 {
    let fast = PatternDoc::reference(id=b.id(), definition=doc).fast(
      id=b.id(),
      factor=TimeScale(@time.Rational(2L, 1L)),
    )
    doc = PatternDoc::stack(id=b.id(), docs=[
      PatternDoc::reference(id=b.id(), definition=doc),
      fast,
    ])
  }
  assert_true(doc.query_cost(1.0).events > 1.0e12)
}

///|
test "MergeControl query_cost accounts for provider depth, magnitude, and point work" {
  let b = { docs: [], serial: 0L, }
  let left = PatternDoc::sequence(id=b.id(), docs=[
    PatternDoc::silence(id=b.id()),
    b.note(0),
  ])
  let g_seq = PatternDoc::sequence(id=b.id(), docs=[
    PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5),
    PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5),
  ])
  let big_scale = TimeScale(@time.Rational(1073741824L, 1L))
  let scale16 = TimeScale(@time.Rational(16L, 1L))
  let slowed_provider = g_seq
    .slow(id=b.id(), factor=big_scale)
    .slow(id=b.id(), factor=big_scale)
    .slow(id=b.id(), factor=scale16)
  let merged = PatternDoc::merge_control(
    id=b.id(),
    left~,
    right=slowed_provider,
  )
  let cost = merged.query_cost(1.0)
  assert_true(cost.magnitude > 1.0e18)
  // Deep provider increases depth.
  let mut deep_provider = PatternDoc::control_atom(
    id=b.id(),
    key=Gain,
    value=0.5,
  )
  for _ in 0..<20 {
    deep_provider = deep_provider.rev(id=b.id())
  }
  let deep_merged = PatternDoc::merge_control(
    id=b.id(),
    left=b.note(0),
    right=deep_provider,
  )
  assert_true(deep_merged.query_cost(1.0).depth > 20)
  // Wide stacked provider increases point-evaluation work.
  let wide_children = Array::makei(100, _ => {
    PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5)
  })
  let wide_provider = PatternDoc::stack(id=b.id(), docs=wide_children)
  let wide_merged = PatternDoc::merge_control(
    id=b.id(),
    left=b.note(0),
    right=wide_provider,
  )
  assert_true(wide_merged.query_cost(1.0).work > 300.0)
}

///|
test "chained MergeControl keeps bus count linear and preserves semantics" {
  let b = { docs: [], serial: 0L, }
  let mut doc = b.note(0)
  for _ in 0..<30 {
    doc = PatternDoc::merge_control(
      id=b.id(),
      left=doc,
      right=PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5),
    )
  }
  let snapshot = doc.lower()
  assert_true(snapshot.buses.length() <= 30)
  let events = snapshot
    .pat()
    .query(TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)))
  assert_eq(events.length(), 1)
  let expected_gain = 1.0 / (1L << 30).to_double()
  guard events[0].value.get(Gain) is Some(actual_gain) else {
    fail("expected Gain value")
  }
  assert_true((actual_gain - expected_gain).abs() < 1.0e-12)
  // Also verify Override nesting (Pan) and mixed-key stacks.
  let mut pan_doc = b.note(0)
  for i in 0..<30 {
    pan_doc = PatternDoc::merge_control(
      id=b.id(),
      left=pan_doc,
      right=PatternDoc::control_atom(
        id=b.id(),
        key=Pan,
        value=(i + 1).to_double() / 30.0,
      ),
    )
  }
  let pan_snap = pan_doc.lower()
  assert_true(pan_snap.buses.length() <= 30)
  let pan_events = pan_snap
    .pat()
    .query(TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)))
  assert_eq(pan_events[0].value.get(Pan), Some(1.0))
  // Mixed keys: inner Pan is kept while inner Gain is chained with outer Gain.
  let left_gain = PatternDoc::merge_control(
    id=b.id(),
    left=b.note(0),
    right=PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5),
  )
  let left_pan = PatternDoc::merge_control(
    id=b.id(),
    left=b.note(1),
    right=PatternDoc::control_atom(id=b.id(), key=Pan, value=-0.5),
  )
  let mixed = PatternDoc::merge_control(
    id=b.id(),
    left=PatternDoc::stack(id=b.id(), docs=[left_gain, left_pan]),
    right=PatternDoc::control_atom(id=b.id(), key=Gain, value=0.2),
  )
  let mixed_events = mixed
    .lower()
    .pat()
    .query(TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)))
  assert_eq(mixed_events.length(), 2)
  assert_eq(mixed_events[0].value.get(Gain), Some(0.1))
  assert_eq(mixed_events[0].value.get(Pan), None)
  assert_eq(mixed_events[1].value.get(Gain), Some(0.2))
  assert_eq(mixed_events[1].value.get(Pan), Some(-0.5))
}

///|
test "BusSignal::eval guards Int64 overflow and cancels before multiplying" {
  let b = { docs: [], serial: 0L, }
  // Reproducer: note("~ 60").gain("[0.5 0.5]/1073741824/1073741824/16")
  // Previously den * ad wrapped to 0L and panicked in time_floor(num, 0L, ...).
  let left = PatternDoc::sequence(id=b.id(), docs=[
    PatternDoc::silence(id=b.id()),
    b.note(0),
  ])
  let g_seq = PatternDoc::sequence(id=b.id(), docs=[
    PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5),
    PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5),
  ])
  let big_scale = TimeScale(@time.Rational(1073741824L, 1L))
  let scale16 = TimeScale(@time.Rational(16L, 1L))
  let provider = g_seq
    .slow(id=b.id(), factor=big_scale)
    .slow(id=b.id(), factor=big_scale)
    .slow(id=b.id(), factor=scale16)
  let doc = PatternDoc::merge_control(id=b.id(), left~, right=provider)
  let events = doc
    .lower()
    .pat()
    .query(TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)))
  assert_eq(events.length(), 1)
  // Overflow falls back safely to absent (no Gain override, no panic).
  assert_eq(events[0].value.get(Gain), None)
  // Pre-multiplication cancellation keeps exact arithmetic when factors cancel.
  let identity_sig = BusSignal::Continuous((t, _) => t, None)
  assert_eq(
    eval_mapped_signal(
      identity_sig, 1073741824L, 1L, 1L, 1073741824L, 0L, 1L, false, 1.0, false,
    ).get(),
    Some(1.0),
  )
  // Direct den == 0L guard never divides by zero.
  let sig = Mapped(TimeMap::sequence(2), [Const(0.5), Const(0.25)])
  assert_true(sig.eval(1L, 0L, false).is_absent())
}

///|
test "constant-provider MergeValues lowers in one layer and preserves semantics" {
  let b = { docs: [], serial: 0L, }
  let chord = PatternDoc::stack(id=b.id(), docs=[
    b.note(0),
    b.note(4),
    b.note(7),
    b.note(11),
    b.note(14),
  ]).slow(id=b.id(), factor=TimeScale(@time.Rational::from_int(8)))
  let const_provider = PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5)
  // A 2-slot constant sequence forces the general merge_at_onset_kernel path
  // for semantic equivalence comparison.
  let seq_provider = PatternDoc::sequence(id=b.id(), docs=[
    PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5),
    PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5),
  ])
  let fast_doc = PatternDoc::merge_values(
    id=b.id(),
    left=chord,
    right=const_provider,
    apply=(left, right) => left.merge(right),
  )
  let general_doc = PatternDoc::merge_values(
    id=b.id(),
    left=chord,
    right=seq_provider,
    apply=(left, right) => left.merge(right),
  )
  // Soundness check on constant-provider MergeValues.
  assert_true(query_cost_holds(fast_doc))
  // Constant provider should be dramatically cheaper than general onset merge.
  let w = 1.0 / 90.0
  assert_true(
    fast_doc.query_cost(w).work < general_doc.query_cost(w).work / 2.0,
  )
  // Identical events across cycle and mid-note boundaries.
  let fast_pat = fast_doc.lower().pat()
  let general_pat = general_doc.lower().pat()
  for
    arc in [
      TimeSpan(@time.Rational::from_int(0), @time.Rational(1L, 90L)),
      TimeSpan(
        @time.Rational(3L, 2L),
        @time.Rational(3L, 2L) + @time.Rational(1L, 90L),
      ),
    ] {
    let fast_evs = fast_pat.query(arc)
    let general_evs = general_pat.query(arc)
    assert_eq(fast_evs.length(), general_evs.length())
    for i in 0..<fast_evs.length() {
      assert_eq(fast_evs[i].whole, general_evs[i].whole)
      assert_eq(fast_evs[i].part, general_evs[i].part)
      assert_eq(fast_evs[i].value.get(Note), general_evs[i].value.get(Note))
      assert_eq(fast_evs[i].value.get(Gain), general_evs[i].value.get(Gain))
    }
  }
}

///|
test "PatternDoc::cost_culprit identifies dominant Reference or StackBranch" {
  let light = PatternDoc::pure(
    id=@identity.PatternNodeId::from_string("light_atom"),
    value=ControlMap::empty(),
  )
  let heavy_inner = PatternDoc::pure(
    id=@identity.PatternNodeId::from_string("heavy_atom"),
    value=ControlMap::empty(),
  )
  let heavy = heavy_inner.slow(
    id=@identity.PatternNodeId::from_string("heavy_slow"),
    factor=TimeScale(@time.Rational(100000000L, 1L)),
  )
  let light_ref = PatternDoc::reference(
    id=@identity.PatternNodeId::from_string("ref_light"),
    definition=light,
  )
  let heavy_ref = PatternDoc::reference(
    id=@identity.PatternNodeId::from_string("ref_heavy"),
    definition=heavy,
  )
  let stacked = PatternDoc::stack(
    id=@identity.PatternNodeId::from_string("top_stack"),
    docs=[light_ref, heavy_ref],
  )
  assert_eq(
    stacked.cost_culprit(Magnitude, 0.0),
    Some(
      CostCulprit::Reference(@identity.PatternNodeId::from_string("ref_heavy")),
    ),
  )
  let unnamed = PatternDoc::stack(
    id=@identity.PatternNodeId::from_string("unnamed_stack"),
    docs=[light, heavy],
  )
  assert_eq(
    unnamed.cost_culprit(Magnitude, 0.0),
    Some(
      CostCulprit::StackBranch(
        @identity.PatternNodeId::from_string("unnamed_stack"),
        2,
      ),
    ),
  )
  assert_eq(heavy.cost_culprit(Magnitude, 0.0), None)
}

///|
test "PatternDoc::iter accounts for split-cycle queries and denominator magnitude" {
  let b : CostDocBuilder = { docs: [], serial: 0L, }
  let seq = PatternDoc::sequence(id=b.id(), docs=[
    b.note(0),
    b.note(2),
    b.note(4),
    b.note(7),
  ])
  let rotated = seq.iter(id=b.id(), cycles=@time.CycleCount(4))
  assert_true(query_cost_holds(rotated))
  let base_cost = seq.query_cost(1.0)
  let rot_cost = rotated.query_cost(1.0)
  // Rotating by 1/4 grows denominator magnitude and accounts for straddling
  // child cycle boundaries when queried over a window.
  assert_true(rot_cost.magnitude >= base_cost.magnitude * 4.0)
  assert_true(rot_cost.work >= base_cost.work)
}
