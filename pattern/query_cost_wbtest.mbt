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
let cost_factors : Array[Rational] = [
  Rational(2L, 1L),
  Rational(3L, 1L),
  Rational(1L, 2L),
  Rational(1L, 3L),
  Rational(3L, 2L),
  Rational(2L, 3L),
  Rational(5L, 4L),
  Rational(4L, 1L),
]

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
  let op = raw.abs() / 19
  let docs = self.docs
  let doc = match raw.abs() % 19 {
    0 | 1 => self.note(op)
    2 => PatternDoc::silence(id=self.id())
    3 => {
      let count = op % 3 + 2
      let members = Array::makei(count, _ => self.pop(op)).rev()
      PatternDoc::sequence(id=self.id(), docs=members)
    }
    4 => {
      let members = [self.pop(op), self.pop(op)]
      PatternDoc::sequence_weighted(id=self.id(), docs=members, weights=[
        op % 4 + 1,
        op / 4 % 3 + 1,
      ])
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
    8 =>
      self
      .pop(op)
      .gate(id=self.id(), factor=Rational((op % 3 + 1).to_int64(), 4L))
    9 => self.pop(op).rev(id=self.id())
    10 =>
      self
      .pop(op)
      .euclid(id=self.id(), k=op % 5, n=op / 5 % 7 + 1, rotation=op / 35)
    11 => self.pop(op).degrade_by(id=self.id(), p=(op % 3).to_double() / 2.0)
    12 =>
      self
      .pop(op)
      .every(id=self.id(), n=op % 3, transform=cost_transform(op / 3))
    13 => self.pop(op).jux(id=self.id(), transform=cost_transform(op))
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
/// counts no more events and work than `query_cost` bounds.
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
      Rational(1L, 90L),
      Rational(2L, 45L),
      Rational(1L, 3L),
      Rational(1L, 1L),
      Rational(3L, 2L),
    ] {
    let w = width.to_double()
    let anywhere = doc.query_cost(w).unwrap()
    let from_start = doc.query_cost(w, from_cycle_start=true).unwrap()
    for origin in [Rational(0L, 1L), Rational(1L, 7L), Rational(1000000L, 1L)] {
      let mut start = origin
      while start < origin + Rational(2L, 1L) {
        let arc = TimeSpan(start, start + width)
        let cost = if start.den == 1L { from_start } else { anywhere }
        for path in paths {
          ignore(take_query_work())
          let events = path(arc)
          let work = take_query_work()
          if events.to_double() > cost.events || work.to_double() > cost.work {
            println(
              "over bound at \{arc.begin.num}/\{arc.begin.den} width \{w}: " +
              "events \{events} > \{cost.events} or work \{work} > \{cost.work}",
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
  assert_eq(note.query_cost(1.0).unwrap().depth, 3)
  let billion = Rational(1000000000L, 1L)
  let slowed = note
    .slow(id=b.id(), factor=billion)
    .slow(id=b.id(), factor=billion)
  assert_eq(slowed.query_cost(1.0).unwrap().depth, 7)
  assert_eq(slowed.query_cost(1.0).unwrap().magnitude, 1.0e18)
  let steps = PatternDoc::sequence(id=b.id(), docs=[
    b.note(1),
    b.note(2),
    b.note(3),
  ]).fast(id=b.id(), factor=Rational(3L, 2L))
  assert_eq(steps.query_cost(1.0).unwrap().magnitude, 9.0)
  let runtime : PatternDoc[ControlMap] = PatternDoc::from_pattern(
    id=b.id(),
    pat=Pat::silence(),
  )
  // Nor has any document that holds it.
  let held = PatternDoc::stack(id=b.id(), docs=[
    b.note(1),
    PatternDoc::reference(id=b.id(), definition=runtime),
  ])
  assert_true(runtime.query_cost(1.0) is None)
  assert_true(held.query_cost(1.0) is None)
}

///|
test "a definition shared at every level is costed once" {
  let b = { docs: [], serial: 0L, }
  let mut doc = b.note(0)
  for _ in 0..<40 {
    let fast = PatternDoc::reference(id=b.id(), definition=doc).fast(
      id=b.id(),
      factor=Rational(2L, 1L),
    )
    doc = PatternDoc::stack(id=b.id(), docs=[
      PatternDoc::reference(id=b.id(), definition=doc),
      fast,
    ])
  }
  assert_true(doc.query_cost(1.0).unwrap().events > 1.0e12)
}
