///|
/// Cost of one bus evaluation per block against the block query the
/// scheduler already makes, over 750 blocks (2 s at 48 kHz / 128).
test "bench/control_bus/per_block" (b : @bench.T) {
  let id = (name : String) => {
    @identity.PatternNodeId::from_string("bus-bench:" + name) catch {
      _ => abort("id")
    }
  }
  let sweep = @pattern.PatternDoc::continuous(
    id=id("sweep"),
    key=LowpassCutoff,
    f=(t, _) => 200.0 + 3800.0 * t,
    signature="sweep",
  )
  let doc = try {
    let chord = @pattern.PatternDoc::stack(
      id=id("chord"),
      docs=[62.0, 65.0, 69.0, 72.0, 76.0].map(pitch => {
        @pattern.PatternDoc::control_atom(
          id=id("chord:\{pitch}"),
          key=Note,
          value=pitch,
        )
      }),
    )
    @pattern.PatternDoc::merge_control(id=id("merge"), left=chord, right=sweep).slow(
      id=id("slow"),
      factor=times(2),
    )
  } catch {
    _ => abort("doc")
  }
  let snapshot = doc.lower() catch { _ => abort("lower") }
  let arcs = Array::makei(750, n => {
    @pattern.TimeSpan(
      @time.Rational((n * 128).to_int64(), 48000L),
      @time.Rational(((n + 1) * 128).to_int64(), 48000L),
    )
  })
  b.bench(name="block query with bus bindings", () => {
    for arc in arcs {
      b.keep(snapshot.query_sourced_events(arc))
    }
  })
  let read = snapshot.query_sourced_events(arcs[0])[0]
    .controls()
    .reader(LowpassCutoff)
    .unwrap()
  b.bench(name="one compiled bus signal per block", () => {
    let mut last = @control.ControlValue::absent()
    for arc in arcs {
      last = read(arc.begin.num, arc.begin.den).or_else(last)
    }
    b.keep(last)
  })
}
