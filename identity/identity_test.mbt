///|
using @identity {
  type PatchNodeId,
  type OccurrenceId,
  type PatternNodeId,
  type Revision,
  type SectionId,
  type SectionLayerId,
  type StableIdError,
}

///|
test "Revision starts at zero and increments" {
  let zero = Revision::zero()
  @debug.assert_eq(zero.value(), 0L)
  @debug.assert_eq(zero.next().value(), 1L)
}

///|
test "Revision::max keeps the newer token" {
  let zero = Revision::zero()
  let one = zero.next()
  @debug.assert_eq(zero.max(one).value(), 1L)
  @debug.assert_eq(one.max(zero).value(), 1L)
}

///|
#derive(Debug)
priv struct RevisionSteps(Int32)

///|
impl @cqc.Arbitrary for RevisionSteps with fn arbitrary(size, rs) {
  @cqc.frequency([(1, @cqc.pure(0)), (5, @cqc.int_range(1, 31, inclusive=true))])
  .map(v => RevisionSteps(v))
  .run(size, rs)
}

///|
impl @cqc.Shrink for RevisionSteps with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 0).map(v => RevisionSteps(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct RevisionPairCase {
  a : RevisionSteps
  b : RevisionSteps
}

///|
test "Revision::combine mixes ordered aggregate tokens" {
  @cqc.check(
    (c : RevisionPairCase) => {
      let mut a = Revision::zero()
      for _ in 0..<c.a.0 {
        a = a.next()
      }
      let mut b = Revision::zero()
      for _ in 0..<c.b.0 {
        b = b.next()
      }
      let expected_val = (a.value() * 65537L + b.value()) % 2147483647L
      @debug.assert_eq(a.combine(b).value(), expected_val)
      if a != b {
        assert_true(a.combine(b) != b.combine(a))
      }
      true
    },
    observe=c => {
      [
        @cqc.classify(c.a.0 == c.b.0, "equal revisions"),
        @cqc.classify(c.a.0 != c.b.0, "distinct ordered pair"),
      ]
    },
    count=80,
  )
}

///|
test "Revision::combine preserves aggregate identity beyond compact value" {
  @cqc.check(
    (steps : RevisionSteps) => {
      let mut rev = Revision::zero()
      for _ in 0..<steps.0 {
        rev = rev.next()
      }
      let aggregate = Revision::zero().combine(rev)
      @debug.assert_eq(aggregate.value(), rev.value())
      assert_true(aggregate != rev)
      true
    },
    observe=steps => [@cqc.classify(steps.0 == 0, "zero.combine(zero)")],
    count=60,
  )
}

///|
test "Revision::max breaks compact value ties deterministically" {
  let zero = Revision::zero()
  let aggregate = zero.combine(zero)
  @debug.assert_eq(zero.value(), aggregate.value())
  assert_true(zero.max(aggregate) == aggregate)
  assert_true(aggregate.max(zero) == aggregate)
}

///|
test "stable IDs accept portable authoring strings" {
  let pattern = PatternNodeId::from_string("pat:intro_1")
  let section = SectionId::from_string("section.intro")
  let layer = SectionLayerId::from_string("layer-main")
  let occurrence = OccurrenceId::from_string("verse:2")
  let graph = PatchNodeId::from_string("graph.node_3")
  @debug.assert_eq(pattern.0, "pat:intro_1")
  @debug.assert_eq(section.0, "section.intro")
  @debug.assert_eq(layer.0, "layer-main")
  @debug.assert_eq(occurrence.0, "verse:2")
  @debug.assert_eq(graph.0, "graph.node_3")
}

///|
test "stable IDs reject empty strings" {
  try OccurrenceId::from_string("") catch {
    error =>
      match error {
        StableIdError::EmptyId => ()
        _ => abort("expected EmptyId")
      }
  } noraise {
    _ => abort("expected EmptyId")
  }
}

///|
test "stable IDs reject non-portable characters" {
  try OccurrenceId::from_string("bad id") catch {
    error =>
      match error {
        StableIdError::InvalidId("bad id") => ()
        _ => abort("expected InvalidId")
      }
  } noraise {
    _ => abort("expected InvalidId")
  }
}

///|
test "decoding gives back every encoded name" {
  for code in 0..<0x800 {
    let name = "a\{code.unsafe_to_char()}\{(code + 1).unsafe_to_char()}f"
    assert_eq(@identity.decode_name(@identity.encode_name(name)), name)
  }
  for name in ["", "verse 2", "v.1", "サビ", "🎹", "a.e9.b"] {
    assert_eq(@identity.decode_name(@identity.encode_name(name)), name)
  }
}

///|
test "what no name encodes to stays as it is" {
  for text in ["a.b", ".61.", ".zz.", ".110000.", "..", ".e9"] {
    assert_eq(@identity.decode_name(text), text)
  }
}
