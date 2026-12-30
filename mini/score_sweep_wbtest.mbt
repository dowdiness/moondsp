///|
/// Endpoints are integer ticks. Enumerating at half ticks samples every
/// open interval as well as every tie, without sorting or folding periods.
test "sealed peaks equal direct interval intersections across multiple wraps" {
  @qc.quick_check_fn_error(
    fn(input : (Byte, Byte, Byte, Byte, Bool)) raise {
      let (x, y, z, n, repeat) = input
      let lengths = [1 + x.to_int() % 5, 1 + y.to_int() % 5, 1 + z.to_int() % 5]
      let period = lengths[0] + lengths[1] + lengths[2]
      let sections = lengths.mapi((i, len) => {
        "section(\"s\{i}\",\{len}/16,note(\"60\"))"
      })
      let parts = lengths.mapi((i, _) => "part(\"p\{i}\",\"s\{i}\")")
      let text = "song(\{sections.join(",")},\{parts.join(",")})" +
        (if repeat { ".repeat()" } else { "" })
      let s = finish_score(PlaybackInput::text(text))
      let costs = [
        {
          ..empty_cost,
          notes: @build.Amount::fixed(@build.Cost(5)),
          reads: @build.Amount::fixed(@build.Cost(1)),
          depth: 2,
        },
        {
          ..empty_cost,
          notes: @build.Amount::fixed(@build.Cost(1)),
          reads: @build.Amount::fixed(@build.Cost(8)),
          depth: 4,
        },
        {
          ..empty_cost,
          notes: @build.Amount::fixed(@build.Cost(2)),
          reads: @build.Amount::fixed(@build.Cost(2)),
          depth: 1,
        },
      ]
      let audit : ScoreAudit = {
        catalog: @palette.Catalog::standard(),
        analyzer: cost_analyzer(s.words),
        at: 0,
        used: s.words.length(),
        parts: costs,
        comparison: 0,
        info: blank_score_info(),
        member_origins: [],
        effects: no_effects,
      }
      for
        width in [period - 1, period, period + 1, 1 + n.to_int() % (4 * period)] {
        let mut events = 0
        let mut reads = 0
        for t in 0..<(2 * period) {
          let mut a = 0
          let mut e = 0
          let mut r = 0
          for _ in 0..<(if repeat { 5 } else { 1 }) {
            for i, len in lengths {
              let b = a + 2 * len
              if a < t + 2 * width && t < b {
                e += costs[i].notes.count.0
                r += costs[i].reads.count.0
              }
              a = b
            }
          }
          events = events.max(e)
          reads = reads.max(r)
        }
        let peak = audit.peak(
            @time.Rational(width.to_int64(), 16L),
            LivePlayback,
          ).peaks
        assert_eq(
          (peak.notes.value.0, peak.reads.value.0, peak.depth),
          (events, reads, 4),
        )
      }
      true
    },
    max_success=200,
  )
}
