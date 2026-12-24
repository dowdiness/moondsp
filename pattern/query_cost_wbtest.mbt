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
  let op = raw.abs() / 22
  let docs = self.docs
  let doc = match raw.abs() % 22 {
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
    21 =>
      self
      .pop(op)
      .scramble(
        id=self.id(),
        scramble=Scramble(
          op % 6 + 1,
          probability=Probability((op / 6 % 3).to_double() / 2.0),
          seed=op / 18 % 5,
        ),
      )
    10 => {
      let pulse = self.pop(op)
      let steps = op / 5 % 7 + 1
      let pulses = op % 5
      let clamped = if pulses > steps { steps } else { pulses }
      pulse.euclid(
        id=self.id(),
        rhythm=@rhythm.Rhythm::euclid(pulses=clamped, steps~, rotation=op / 35) catch {
          _ => abort("validated euclid arguments")
        },
      )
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
          f=t => t.to_double(),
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
  let paths : Array[(TimeSpan) -> Int32 raise QueryError] = [
    arc => untracked.pat().query(arc).length(),
  ]
  for entry in untracked.entries() {
    paths.push(arc => entry.query(arc).length())
  }
  for entry in tracked.entries() {
    paths.push(arc => entry.query(arc).length())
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
        let cost = if start.denominator() == 1L { from_start } else { anywhere }
        // The query's times over their common denominator, as every time
        // derived from both ends is, reaching to the end of their cycle.
        let common = arc.begin.denominator() /
          @clock_grid.gcd(arc.begin.denominator(), arc.end_.denominator()) *
          arc.end_.denominator()
        let own = ((arc.begin.numerator().abs() *
        (common / arc.begin.denominator())).max(
          arc.end_.numerator().abs() * (common / arc.end_.denominator()),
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
              "over bound at \{arc.begin.numerator()}/\{arc.begin.denominator()} width \{w}: " +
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
  @cqc.check(
    (c : MergeCostCase) => {
      let b = { docs: [], serial: 0L, }
      let depth_n = c.depth_n.0
      let width_n = c.width_n.0
      let extra_scale = c.extra_scale.0
      let left = PatternDoc::sequence(id=b.id(), docs=[
        PatternDoc::silence(id=b.id()),
        b.note(0),
      ])
      let g_seq = PatternDoc::sequence(id=b.id(), docs=[
        PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5),
        PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5),
      ])
      let big_scale = TimeScale(@time.Rational(1073741824L, 1L))
      let slowed_provider = g_seq
        .slow(id=b.id(), factor=big_scale)
        .slow(id=b.id(), factor=big_scale)
        .slow(id=b.id(), factor=TimeScale(@time.Rational(extra_scale, 1L)))
      let merged = PatternDoc::merge_control(
        id=b.id(),
        left~,
        right=slowed_provider,
      )
      assert_true(merged.query_cost(1.0).magnitude > 1.0e18)

      let mut deep_provider = PatternDoc::control_atom(
        id=b.id(),
        key=Gain,
        value=0.5,
      )
      for _ in 0..<depth_n {
        deep_provider = deep_provider.rev(id=b.id())
      }
      let deep_merged = PatternDoc::merge_control(
        id=b.id(),
        left=b.note(0),
        right=deep_provider,
      )
      assert_true(deep_merged.query_cost(1.0).depth > depth_n)

      let wide_children = Array::makei(width_n, _ => {
        PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5)
      })
      let wide_provider = PatternDoc::stack(id=b.id(), docs=wide_children)
      let wide_merged = PatternDoc::merge_control(
        id=b.id(),
        left=b.note(0),
        right=wide_provider,
      )
      assert_true(wide_merged.query_cost(1.0).work > width_n.to_double() * 2.0)
      true
    },
    count=25,
  )
}

///|
test "chained MergeControl keeps bus count linear and preserves semantics" {
  @feat.small_check_error(
    (chain : ChainLengthCase) => {
      let n = chain.0
      let b = { docs: [], serial: 0L, }
      let mut doc = b.note(0)
      for _ in 0..<n {
        doc = PatternDoc::merge_control(
          id=b.id(),
          left=doc,
          right=PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5),
        )
      }
      let snapshot = doc.lower()
      assert_true(snapshot.compiled.buses.length() <= n)
      let events = snapshot
        .pat()
        .query(
          TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)),
        )
      assert_eq(events.length(), 1)
      let expected_gain = 1.0 / (1L << n).to_double()
      guard events[0].value.get(Gain) is Some(actual_gain) else {
        fail("expected Gain value")
      }
      assert_true((actual_gain - expected_gain).abs() < 1.0e-12)

      let mut pan_doc = b.note(0)
      for i in 0..<n {
        pan_doc = PatternDoc::merge_control(
          id=b.id(),
          left=pan_doc,
          right=PatternDoc::control_atom(
            id=b.id(),
            key=Pan,
            value=(i + 1).to_double() / n.to_double(),
          ),
        )
      }
      let pan_snap = pan_doc.lower()
      assert_true(pan_snap.compiled.buses.length() <= n)
      let pan_events = pan_snap
        .pat()
        .query(
          TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)),
        )
      assert_eq(pan_events[0].value.get(Pan), Some(1.0))
    },
    max_size=27,
  )
}

///|
test "BusSignal::eval guards Int64 overflow and cancels before multiplying" {
  @cqc.check(
    (c : OverflowScaleCase) => {
      let b = { docs: [], serial: 0L, }
      let s1 = c.s1.0
      let s2 = c.s2.0
      let left = PatternDoc::sequence(id=b.id(), docs=[
        PatternDoc::silence(id=b.id()),
        b.note(0),
      ])
      let g_seq = PatternDoc::sequence(id=b.id(), docs=[
        PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5),
        PatternDoc::control_atom(id=b.id(), key=Gain, value=0.5),
      ])
      let big_scale = TimeScale(@time.Rational(s1, 1L))
      let extra_scale = TimeScale(@time.Rational(s2, 1L))
      let provider = g_seq
        .slow(id=b.id(), factor=big_scale)
        .slow(id=b.id(), factor=big_scale)
        .slow(id=b.id(), factor=extra_scale)
      let doc = PatternDoc::merge_control(id=b.id(), left~, right=provider)
      let arc = TimeSpan(
        @time.Rational::from_int(0),
        @time.Rational::from_int(1),
      )
      let result = Ok(doc.lower().pat().query(arc)) catch { e => Err(e) }
      assert_true(result is Err(TimeOverflow))
      let identity_sig = BusSignal::Continuous(t => t.to_double(), None)
      let scaled = identity_sig.through(TimeMap::scaled(big_scale.inverse()))
      assert_eq(scaled.eval(@time.Rational(s1, 1L), false).get(), Some(1.0))
      true
    },
    count=30,
  )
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
test "PatternDoc::cost_shares identifies dominant Reference or StackBranch" {
  @feat.small_check_error(
    (c : CulpritLayoutCase) => {
      let total = c.total
      let heavy_pos = c.heavy_pos
      let heavy_inner = PatternDoc::pure(
        id=@identity.PatternNodeId::from_string("heavy_atom"),
        value=ControlMap::empty(),
      )
      let heavy = heavy_inner.slow(
        id=@identity.PatternNodeId::from_string("heavy_slow"),
        factor=TimeScale(@time.Rational(100000000L, 1L)),
      )
      let refs = Array::makei(total, i => {
        if i == heavy_pos {
          PatternDoc::reference(
            id=@identity.PatternNodeId::from_string("ref_heavy"),
            definition=heavy,
          )
        } else {
          PatternDoc::reference(
            id=@identity.PatternNodeId::from_string("ref_light_\{i}"),
            definition=PatternDoc::pure(
              id=@identity.PatternNodeId::from_string("light_atom_\{i}"),
              value=ControlMap::empty(),
            ),
          )
        }
      })
      let stacked = PatternDoc::stack(
        id=@identity.PatternNodeId::from_string("top_stack"),
        docs=refs,
      )
      assert_eq(stacked.cost_shares(Magnitude, 0.0).map(e => e.0), [
        CostCulprit::Reference(
          @identity.PatternNodeId::from_string("ref_heavy"),
          label=None,
        ),
      ])
      let unnamed_docs = Array::makei(total, i => {
        if i == heavy_pos {
          heavy
        } else {
          PatternDoc::pure(
            id=@identity.PatternNodeId::from_string("u_light_\{i}"),
            value=ControlMap::empty(),
          )
        }
      })
      let unnamed = PatternDoc::stack(
        id=@identity.PatternNodeId::from_string("unnamed_stack"),
        docs=unnamed_docs,
      )
      assert_eq(unnamed.cost_shares(Magnitude, 0.0).map(e => e.0), [
        CostCulprit::StackBranch(
          @identity.PatternNodeId::from_string("unnamed_stack"),
          heavy_pos + 1,
        ),
      ])
      assert_eq(heavy.cost_shares(Magnitude, 0.0), [])
    },
    max_size=14,
  )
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

///|
#derive(Debug)
priv struct CostDepth(Int32)

///|
impl @cqc.Arbitrary for CostDepth with fn arbitrary(size, rs) {
  @cqc.int_range(5, 24, inclusive=true).map(n => CostDepth(n)).run(size, rs)
}

///|
impl @cqc.Shrink for CostDepth with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 5).map(d => CostDepth(5 + d))
}

///|
#derive(Debug)
priv struct CostWidth(Int32)

///|
impl @cqc.Arbitrary for CostWidth with fn arbitrary(size, rs) {
  @cqc.int_range(10, 49, inclusive=true).map(n => CostWidth(n)).run(size, rs)
}

///|
impl @cqc.Shrink for CostWidth with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 10).map(d => CostWidth(10 + d))
}

///|
#derive(Debug)
priv struct CostExtraScale(Int64)

///|
impl @cqc.Arbitrary for CostExtraScale with fn arbitrary(size, rs) {
  @cqc.int_range(2, 17, inclusive=true)
  .map(n => CostExtraScale(n.to_int64()))
  .run(size, rs)
}

///|
impl @cqc.Shrink for CostExtraScale with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 2L).map(d => CostExtraScale(2L + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct MergeCostCase {
  depth_n : CostDepth
  width_n : CostWidth
  extra_scale : CostExtraScale
}

///|
#derive(Debug)
priv struct ChainLengthCase(Int32)

///|
impl @feat.Enumerable for ChainLengthCase with fn enumerate() {
  @feat.finite(@list.List([ for n in 4..<=30 => ChainLengthCase(n) ]))
}

///|
#derive(Debug)
priv struct BigScale1(Int64)

///|
impl @cqc.Arbitrary for BigScale1 with fn arbitrary(size, rs) {
  @cqc.int_range(0, 1023, inclusive=true)
  .map(d => BigScale1(1073741824L + d.to_int64()))
  .run(size, rs)
}

///|
impl @cqc.Shrink for BigScale1 with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 1073741824L).map(d => BigScale1(1073741824L + d))
}

///|
#derive(Debug)
priv struct ExtraScale2(Int64)

///|
impl @cqc.Arbitrary for ExtraScale2 with fn arbitrary(size, rs) {
  @cqc.int_range(8, 39, inclusive=true)
  .map(n => ExtraScale2(n.to_int64()))
  .run(size, rs)
}

///|
impl @cqc.Shrink for ExtraScale2 with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 8L).map(d => ExtraScale2(8L + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct OverflowScaleCase {
  s1 : BigScale1
  s2 : ExtraScale2
}

///|
#derive(Debug)
priv struct CulpritLayoutCase {
  total : Int32
  heavy_pos : Int32
}

///|
impl @feat.Enumerable for CulpritLayoutCase with fn enumerate() {
  let cases : Array[CulpritLayoutCase] = []
  for total in 2..<=5 {
    for heavy_pos in 0..<total {
      cases.push(CulpritLayoutCase::{ total, heavy_pos, })
    }
  }
  @feat.finite(@list.List(cases))
}

///|
test "single named reference event share matches total query_cost across arbitrary transforms" {
  let prop = (ops : Array[Int32]) => {
    try {
      let builder = { docs: [], serial: 0L, }
      let base = builder.note(0)
      let ref_id = builder.id()
      let epoch = @identity.SourceEpoch::SourceEpoch(1L)
      let mut doc = PatternDoc::reference_with_binding(
        id=ref_id,
        resolved_reference=ResolvedReference::ResolvedReference(
          definition=base,
          definition_id=@identity.DefinitionId::DefinitionId(epoch, 1L),
          reference=@identity.ReferenceId::ReferenceId(epoch, 1L),
          binding=@identity.ReferenceBindingId::ReferenceBindingId(epoch, 1L),
        ),
      )
      for raw in ops[:ops.length().min(6)] {
        let op = raw.abs() / 11
        doc = match raw.abs() % 11 {
          0 =>
            doc.fast(
              id=builder.id(),
              factor=cost_factors[op % cost_factors.length()],
            )
          1 =>
            doc.slow(
              id=builder.id(),
              factor=cost_factors[op % cost_factors.length()],
            )
          2 => doc.rev(id=builder.id())
          3 => doc.ply(id=builder.id(), count=PlyCount(op % 3 + 1))
          4 => doc.iter(id=builder.id(), cycles=@time.CycleCount(op % 4 + 1))
          5 => {
            let steps = op / 5 % 5 + 1
            let pulses = op % steps + 1
            doc.euclid(
              id=builder.id(),
              rhythm=@rhythm.Rhythm::euclid(pulses~, steps~, rotation=0) catch {
                _ => abort("validated euclid arguments")
              },
            )
          }
          6 =>
            doc.degrade_by(
              id=builder.id(),
              p=Probability((op % 3).to_double() / 2.0),
            )
          7 => {
            let transformed = match cost_transform(op) {
              Fast(factor) => doc.fast(id=builder.id(), factor~)
              Slow(factor) => doc.slow(id=builder.id(), factor~)
              Reverse => doc.rev(id=builder.id())
            }
            doc.every(
              id=builder.id(),
              n=@time.CycleCount(op % 4 + 1),
              transformed~,
            )
          }
          8 => {
            let transformed = match cost_transform(op) {
              Fast(factor) => doc.fast(id=builder.id(), factor~)
              Slow(factor) => doc.slow(id=builder.id(), factor~)
              Reverse => doc.rev(id=builder.id())
            }
            doc.jux(id=builder.id(), transformed~)
          }
          9 => {
            let sig = PatternDoc::continuous(
              id=builder.id(),
              key=Gain,
              f=t => t.to_double(),
              signature="ramp",
            )
            PatternDoc::merge_control(id=builder.id(), left=doc, right=sig)
          }
          _ =>
            doc.with_source_frame(
              frame=@identity.SourceFrameId::SourceFrameId(
                epoch,
                builder.serial + 1L,
              ),
            )
        }
      }
      for width in [0.0, 1.0 / 375.0, 0.25, 1.0] {
        let total = doc.query_cost(width).events
        let shares = doc.cost_shares(Events, width)
        if total == 0.0 {
          if !shares.is_empty() {
            return false
          }
        } else {
          guard shares[:] is [(Reference(found_id, label=None), value)] else {
            return false
          }
          if found_id != ref_id {
            return false
          }
          let tol = 1.0e-9 * total.max(1.0)
          if (value - total).abs() > tol {
            return false
          }
        }
      }
      true
    } catch {
      _ => false
    }
  }
  @qc.quick_check_fn(prop, max_success=100)
}

///|
test "cost_shares propagates reference label from reference and reference_with_binding" {
  let builder = { docs: [], serial: 0L, }
  let a = builder.note(0)
  let id1 = builder.id()
  let r1 = PatternDoc::reference(id=id1, definition=a, label="drums")
  let shares1 = r1.cost_shares(Events, 1.0)
  guard shares1[:] is [(Reference(found1, label=Some("drums")), _)] else {
    fail(
      "expected Reference with label Some(\"drums\"), got \{@debug.to_string(shares1)}",
    )
  }
  assert_eq(found1, id1)

  let epoch = @identity.SourceEpoch::SourceEpoch(1L)
  let resolved = ResolvedReference::ResolvedReference(
    definition=a,
    definition_id=@identity.DefinitionId::DefinitionId(epoch, 1L),
    reference=@identity.ReferenceId::ReferenceId(epoch, 1L),
    binding=@identity.ReferenceBindingId::ReferenceBindingId(epoch, 1L),
  )
  let id2 = builder.id()
  let r2 = PatternDoc::reference_with_binding(
    id=id2,
    resolved_reference=resolved,
    label="bass",
  )
  let shares2 = r2.cost_shares(Events, 1.0)
  guard shares2[:] is [(Reference(found2, label=Some("bass")), _)] else {
    fail(
      "expected Reference with label Some(\"bass\"), got \{@debug.to_string(shares2)}",
    )
  }
  assert_eq(found2, id2)
}

///|
test "non-attributable stack does not emit StackBranch culprits" {
  let builder = { docs: [], serial: 0L, }
  let a = builder.note(0)
  let b = builder.note(1)
  let chord = PatternDoc::stack(
    id=builder.id(),
    docs=[a, b],
    attributable=false,
  )
  assert_eq(chord.cost_shares(Events, 1.0).length(), 0)
  // Wrapped inside a labelled reference, attribution stays on the reference,
  // not delegated into chord tones.
  let ref_id = builder.id()
  let layer = PatternDoc::reference(id=ref_id, definition=chord, label="pad")
  let shares = layer.cost_shares(Events, 1.0)
  guard shares[:] is [(Reference(found_id, label=Some("pad")), value)] else {
    fail(
      "expected Reference with label Some(\"pad\"), got \{@debug.to_string(shares)}",
    )
  }
  assert_eq(found_id, ref_id)
  assert_true(value > 0.0)
}

///|
test "cost_shares does not collide across independent definitions reusing the same node IDs" {
  let shared_atom_id = @identity.PatternNodeId::from_string("shared_leaf")
  let shared_op_id = @identity.PatternNodeId::from_string("shared_op")
  let shared_inner_ref_id = @identity.PatternNodeId::from_string("shared_inner")
  let shared_wrap_id = @identity.PatternNodeId::from_string("shared_wrap")

  let drums_def = PatternDoc::atom(id=shared_atom_id, value=1)
  let bass_def = PatternDoc::atom(id=shared_atom_id, value=2).fast(
    id=shared_op_id,
    factor=TimeScale::TimeScale(@time.Rational::from_int(8)),
  )

  // Two independent delegatable wrapper definitions that reuse identical
  // internal node IDs ("shared_wrap" and "shared_inner").
  let drums_inner = PatternDoc::reference(
    id=shared_inner_ref_id,
    definition=drums_def,
    label="drums",
  )
  let bass_inner = PatternDoc::reference(
    id=shared_inner_ref_id,
    definition=bass_def,
    label="bass",
  )
  let drums_wrap = PatternDoc::stack(id=shared_wrap_id, docs=[drums_inner])
  let bass_wrap = PatternDoc::stack(id=shared_wrap_id, docs=[bass_inner])

  let outer_drums = PatternDoc::reference(
    id=@identity.PatternNodeId::from_string("outer_drums"),
    definition=drums_wrap,
    label="outer_drums",
  )
  let outer_bass = PatternDoc::reference(
    id=@identity.PatternNodeId::from_string("outer_bass"),
    definition=bass_wrap,
    label="outer_bass",
  )

  let stack_ab = PatternDoc::stack(
    id=@identity.PatternNodeId::from_string("stack_ab"),
    docs=[outer_drums, outer_bass],
  )
  let stack_ba = PatternDoc::stack(
    id=@identity.PatternNodeId::from_string("stack_ba"),
    docs=[outer_bass, outer_drums],
  )

  for metric in [QueryCostMetric::Events, QueryCostMetric::Work] {
    let shares_ab = stack_ab.cost_shares(metric, 1.0)
    let shares_ba = stack_ba.cost_shares(metric, 1.0)
    assert_eq(shares_ab.length(), 2)
    assert_eq(shares_ba.length(), 2)
    let map_ab : Map[String, Double] = Map([])
    for pair in shares_ab {
      guard pair.0 is Reference(_, label=Some(name)) else {
        fail("expected labelled Reference culprit")
      }
      map_ab[name] = pair.1
    }
    let map_ba : Map[String, Double] = Map([])
    for pair in shares_ba {
      guard pair.0 is Reference(_, label=Some(name)) else {
        fail("expected labelled Reference culprit")
      }
      map_ba[name] = pair.1
    }
    assert_eq(map_ab["drums"], map_ba["drums"])
    assert_eq(map_ab["bass"], map_ba["bass"])
    assert_true(map_ab["bass"] > map_ab["drums"])
  }
}

///|
test "query_cost bounds weighted sequence [5, 6, 5] under scramble(3) on narrow 2/45 window" {
  let builder = { docs: [], serial: 0L, }
  let weighted = PatternDoc::sequence_weighted(
    id=builder.id(),
    slots=WeightedSlots([
      (builder.note(0), 5),
      (builder.note(1), 6),
      (builder.note(2), 5),
    ]),
  )
  let doc = weighted.scramble(id=builder.id(), scramble=Scramble::Scramble(3))
  assert_true(query_cost_holds(doc))
}
