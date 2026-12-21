///|
#derive(Debug)
priv enum ParityLeaf {
  Drums(Array[String])
  Samples(Array[String])
  Notes(Array[String])
  Chord(String, String?, String?)
}

///|
#derive(Debug)
priv enum ParityOp {
  Fast(Int32)
  Slow(Int32)
  Rev
  Iter(Int32)
  Ply(Int32)
  Paren
  EveryRev(Int32)
  EveryFast(Int32)
  JuxRev
  DegradeBy
  VoiceSamples(String)
  VoiceInstrument(String)
  ScalarGain
  ScalarPan
  ScalarGate
  PatternGain
  SignalLpf
  Slice(Int32, String)
}

///|
#derive(Debug)
priv struct ParityPatternCase {
  let_prefix : Bool
  leaf : ParityLeaf
  ops : Array[ParityOp]
  stacked_layer : ParityLeaf?
}

///|
#derive(Debug)
priv struct ParitySongCase {
  bpm : Int32?
  repeat : Bool
  let_prefix : Bool
  section_a_cycles : Int32
  section_a : ParityPatternCase
  section_b : (Int32, ParityPatternCase)?
  use_gap : Bool
}

///|
let drum_tokens : Array[String] = [
  "bd", "sd", "hh", "cp", "~", "bd*2", "hh/2", "bd(3,8)", "bd(5,4)", "bd(0,4)", "sd(3,4,1)",
  "bd@2", "hh?",
]

///|
let sample_tokens : Array[String] = [
  "burst", "piano_c4", "ping", "bd", "~", "burst*2", "burst(5,4)", "ping(3,4,1)",
  "burst@2",
]

///|
let note_tokens : Array[String] = [
  "C4", "E4", "G4", "A3", "C2", "~", "C4*2", "E4/2", "G4(5,4)", "C4(3,4,1)", "E4@2",
  "G4?",
]

///|
let chord_specs : Array[(String, String?, String?)] = [
  ("C", None, None),
  ("C", Some("C2 B2"), None),
  ("Am7", Some("C3 G4"), Some("drop2")),
  ("C F G", Some("C3 G4"), Some("drop2")),
  ("Fmaj7", None, Some("drop2")),
]

///|
let voice_sample_patterns : Array[String] = [
  "burst piano_c4", "ping piano_c4", "burst", "piano_c4 burst",
]

///|
let voice_instruments : Array[String] = ["pluck", "pad"]

///|
fn gen_tokens(
  pool : Array[String],
  size : Int32,
  rs : @cqc.RandomState,
) -> Array[String] {
  let count = @cqc.int_range(1, 3, inclusive=true).run(size, rs)
  let out : Array[String] = []
  for _ in 0..<count {
    let idx = @cqc.int_range(0, pool.length(), inclusive=false).run(size, rs)
    out.push(pool[idx])
  }
  out
}

///|
impl @cqc.Arbitrary for ParityLeaf with fn arbitrary(size, rs) {
  let kind = @cqc.int_range(0, 4, inclusive=false).run(size, rs)
  match kind {
    0 => Drums(gen_tokens(drum_tokens, size, rs))
    1 => Samples(gen_tokens(sample_tokens, size, rs))
    2 => Notes(gen_tokens(note_tokens, size, rs))
    _ => {
      let idx = @cqc.int_range(0, chord_specs.length(), inclusive=false).run(
        size, rs,
      )
      let (sym, range, spacing) = chord_specs[idx]
      Chord(sym, range, spacing)
    }
  }
}

///|
impl @cqc.Shrink for ParityLeaf with fn shrink(self) {
  match self {
    Drums(items) if items.length() > 1 => [ParityLeaf::Drums([items[0]])].iter()
    Samples(items) if items.length() > 1 =>
      [ParityLeaf::Samples([items[0]])].iter()
    Notes(items) if items.length() > 1 => [ParityLeaf::Notes([items[0]])].iter()
    Chord(sym, Some(_), spacing) =>
      [ParityLeaf::Chord(sym, None, spacing)].iter()
    Chord(sym, range, Some(_)) => [ParityLeaf::Chord(sym, range, None)].iter()
    _ => Iter::empty()
  }
}

///|
impl @cqc.Arbitrary for ParityOp with fn arbitrary(size, rs) {
  let kind = @cqc.int_range(0, 22, inclusive=false).run(size, rs)
  match kind {
    0 => Fast(@cqc.int_range(2, 3, inclusive=true).run(size, rs))
    1 => Slow(@cqc.int_range(2, 3, inclusive=true).run(size, rs))
    2 => Rev
    3 => Iter(@cqc.int_range(2, 3, inclusive=true).run(size, rs))
    4 => Ply(2)
    5 => Paren
    6 => EveryRev(@cqc.int_range(2, 3, inclusive=true).run(size, rs))
    7 => EveryFast(@cqc.int_range(2, 3, inclusive=true).run(size, rs))
    8 => JuxRev
    9 => DegradeBy
    10 | 11 | 12 => {
      let idx = @cqc.int_range(
        0,
        voice_sample_patterns.length(),
        inclusive=false,
      ).run(size, rs)
      VoiceSamples(voice_sample_patterns[idx])
    }
    13 => {
      let idx = @cqc.int_range(0, voice_instruments.length(), inclusive=false).run(
        size, rs,
      )
      VoiceInstrument(voice_instruments[idx])
    }
    14 => ScalarGain
    15 => ScalarPan
    16 => ScalarGate
    17 => PatternGain
    18 => SignalLpf
    _ => Slice(4, "0 2 1 3")
  }
}

///|
impl @cqc.Arbitrary for ParityPatternCase with fn arbitrary(size, rs) {
  let let_prefix = @cqc.int_range(0, 3, inclusive=false).run(size, rs) == 0
  let leaf : ParityLeaf = @cqc.Arbitrary::arbitrary(size, rs)
  let op_count = @cqc.int_range(0, 3, inclusive=true).run(size, rs)
  let ops : Array[ParityOp] = []
  for _ in 0..<op_count {
    ops.push(@cqc.Arbitrary::arbitrary(size, rs))
  }
  let stacked_layer = if @cqc.int_range(0, 3, inclusive=false).run(size, rs) ==
    0 {
    Some(@cqc.Arbitrary::arbitrary(size, rs))
  } else {
    None
  }
  { let_prefix, leaf, ops, stacked_layer, }
}

///|
impl @cqc.Shrink for ParityPatternCase with fn shrink(self) {
  let out : Array[ParityPatternCase] = []
  if self.ops.length() > 0 {
    let trimmed = self.ops[:self.ops.length() - 1].to_owned()
    out.push({ ..self, ops: trimmed, })
  }
  if self.stacked_layer is Some(_) {
    out.push({ ..self, stacked_layer: None, })
  }
  if self.let_prefix {
    out.push({ ..self, let_prefix: false, })
  }
  for shrunk_leaf in @cqc.Shrink::shrink(self.leaf) {
    out.push({ ..self, leaf: shrunk_leaf, })
  }
  out.iter()
}

///|
impl @cqc.Arbitrary for ParitySongCase with fn arbitrary(size, rs) {
  let bpm = match @cqc.int_range(0, 3, inclusive=false).run(size, rs) {
    0 => None
    1 => Some(96)
    _ => Some(120)
  }
  let repeat = @cqc.int_range(0, 2, inclusive=false).run(size, rs) == 0
  let let_prefix = @cqc.int_range(0, 2, inclusive=false).run(size, rs) == 0
  let section_a_cycles = @cqc.int_range(1, 2, inclusive=true).run(size, rs)
  let section_a : ParityPatternCase = @cqc.Arbitrary::arbitrary(size, rs)
  let section_b = if @cqc.int_range(0, 2, inclusive=false).run(size, rs) == 0 {
    let cycles = @cqc.int_range(1, 2, inclusive=true).run(size, rs)
    let pat : ParityPatternCase = @cqc.Arbitrary::arbitrary(size, rs)
    Some((cycles, pat))
  } else {
    None
  }
  let use_gap = @cqc.int_range(0, 3, inclusive=false).run(size, rs) == 0
  { bpm, repeat, let_prefix, section_a_cycles, section_a, section_b, use_gap, }
}

///|
impl @cqc.Shrink for ParitySongCase with fn shrink(self) {
  let out : Array[ParitySongCase] = []
  if self.section_b is Some(_) {
    out.push({ ..self, section_b: None, })
  }
  if self.use_gap {
    out.push({ ..self, use_gap: false, })
  }
  if self.repeat {
    out.push({ ..self, repeat: false, })
  }
  if self.let_prefix {
    out.push({ ..self, let_prefix: false, })
  }
  for shrunk_a in @cqc.Shrink::shrink(self.section_a) {
    out.push({ ..self, section_a: shrunk_a, })
  }
  out.iter()
}

///|
fn ParityLeaf::is_pitched(self : ParityLeaf) -> Bool {
  match self {
    Notes(_) | Chord(_, _, _) => true
    Drums(_) | Samples(_) => false
  }
}

///|
fn ParityLeaf::is_samples(self : ParityLeaf) -> Bool {
  match self {
    Samples(_) => true
    _ => false
  }
}

///|
fn ParityLeaf::to_expr(self : ParityLeaf) -> String {
  match self {
    Drums(items) => "s(\"\{items.join(" ")}\")"
    Samples(items) => "s(\"\{items.join(" ")}\")"
    Notes(items) => "note(\"\{items.join(" ")}\")"
    Chord(sym, range, spacing) => {
      let mut expr = "chord(\"\{sym}\")"
      if range is Some(r) {
        expr = "\{expr}.range(\"\{r}\")"
      }
      if spacing is Some(sp) {
        expr = "\{expr}.spacing(\"\{sp}\").voiceLead(\"common\")"
      }
      expr
    }
  }
}

///|
fn ParityLeaf::has_clamped_euclid(self : ParityLeaf) -> Bool {
  match self {
    Drums(items) | Samples(items) | Notes(items) =>
      items.iter().any(t => t.contains("(5,4)"))
    Chord(_, _, _) => false
  }
}

///|
fn ParityLeaf::has_chord_range(self : ParityLeaf) -> Bool {
  match self {
    Chord(_, Some(_), _) => true
    _ => false
  }
}

///|
fn apply_parity_op(
  expr : String,
  op : ParityOp,
  is_pitched : Bool,
  is_samples : Bool,
) -> String {
  match op {
    Fast(n) => "\{expr}.fast(\{n})"
    Slow(n) => "\{expr}.slow(\{n})"
    Rev => "\{expr}.rev()"
    Iter(n) => "\{expr}.iter(\{n})"
    Ply(n) => "\{expr}.ply(\{n})"
    Paren => "(\{expr})"
    EveryRev(n) => "\{expr}.every(\{n}, rev())"
    EveryFast(n) => "\{expr}.every(\{n}, fast(2))"
    JuxRev => "\{expr}.jux(rev())"
    DegradeBy => "\{expr}.degradeBy(0.35)"
    VoiceSamples(voices) =>
      if is_pitched {
        "\{expr}.s(\"\{voices}\")"
      } else {
        expr
      }
    VoiceInstrument(inst) =>
      if is_pitched {
        "\{expr}.s(\"\{inst}\")"
      } else {
        expr
      }
    ScalarGain => "\{expr}.gain(0.6)"
    ScalarPan => "\{expr}.pan(-0.25)"
    ScalarGate => "\{expr}.gate(0.5)"
    PatternGain => "\{expr}.gain(\"0.4 0.8\")"
    SignalLpf => "\{expr}.lpf(sine.range(400, 1600))"
    Slice(count, indices) =>
      if is_samples {
        "\{expr}.slice(\{count}, \"\{indices}\")"
      } else {
        expr
      }
  }
}

///|
fn ParityPatternCase::to_inline_expr(
  self : ParityPatternCase,
  base_name? : String,
) -> String {
  let pitched = self.leaf.is_pitched()
  let samples = self.leaf.is_samples()
  let mut expr = match base_name {
    Some(name) => name
    None => self.leaf.to_expr()
  }
  for op in self.ops {
    expr = apply_parity_op(expr, op, pitched, samples)
  }
  match self.stacked_layer {
    Some(extra) => "(\{expr}) + (\{extra.to_expr()})"
    None => expr
  }
}

///|
fn ParityPatternCase::to_source(self : ParityPatternCase) -> String {
  if self.let_prefix {
    let body = self.to_inline_expr(base_name="base")
    "let base = \{self.leaf.to_expr()}; \{body}"
  } else {
    self.to_inline_expr()
  }
}

///|
fn ParitySongCase::to_sources(self : ParitySongCase) -> (String, String) {
  let prefix = if self.let_prefix {
    "let hook = \{self.section_a.leaf.to_expr()}; "
  } else {
    ""
  }
  let body_a = if self.let_prefix {
    self.section_a.to_inline_expr(base_name="hook")
  } else {
    self.section_a.to_inline_expr()
  }
  let args : Array[String] = []
  if self.bpm is Some(b) {
    args.push("bpm(\{b})")
  }
  args.push("section(\"a\", \{self.section_a_cycles}, \{body_a})")
  if self.section_b is Some((cycles_b, pat_b)) {
    args.push("section(\"b\", \{cycles_b}, \{pat_b.to_inline_expr()})")
  }
  args.push("part(\"p1\", \"a\")")
  if self.section_b is Some(_) {
    if self.use_gap {
      args.push("part(\"p2\", \"b\", \{self.section_a_cycles + 1})")
    } else {
      args.push("part(\"p2\", \"b\")")
    }
  }
  let base = prefix + "song(\{args.join(", ")})"
  let direct_source = if self.repeat { "\{base}.repeat()" } else { base }
  (direct_source, base)
}

///|
fn compile_prepared_to_score(
  prepared : PreparedScore,
) -> (CompiledScore, ScoreInfo) raise SourceProblem {
  let window = calibrated_window()
  let hz = 48000
  let keys = FixedArray::make(pool_count, score_controls)
  let stage = match prepared.body {
    Tracked(tracked, _) => Write(tracked)
    Direct(direct, _) => WriteDirect(direct)
  }
  let job = score_job(stage, window, hz, keys)
  let compiled = for result = job.advance() {
    if result is Some(s) {
      break s
    }
    continue job.advance()
  }
  (compiled, prepared.info())
}

///|
fn check_compiled_parity(
  direct_prepared : PreparedScore,
  parsed_prepared : PreparedScore,
  label : String,
) -> Bool raise {
  let direct_res : Result[(CompiledScore, ScoreInfo), SourceProblem] = Ok(
    compile_prepared_to_score(direct_prepared),
  ) catch {
    e => Err(e)
  }
  let parsed_res : Result[(CompiledScore, ScoreInfo), SourceProblem] = Ok(
    compile_prepared_to_score(parsed_prepared),
  ) catch {
    e => Err(e)
  }
  let ((direct, direct_info), (parsed, parsed_info)) = match
    (direct_res, parsed_res) {
    (Ok(d), Ok(p)) => (d, p)
    (Err(OverLimit(_)), Err(OverLimit(_))) => return true
    (Err(e1), Err(e2)) =>
      fail("unexpected error pair for \{label}: direct=\{e1} parsed=\{e2}")
    (Ok(_), Err(e)) =>
      fail("direct compiled but parsed failed for \{label}: \{e}")
    (Err(e), Ok(_)) =>
      fail("parsed compiled but direct failed for \{label}: \{e}")
  }
  // 1. Sample selection parity (heard-only samples in exact order)
  let direct_samples = direct_info.samples().map(s => s.number())
  let parsed_samples = parsed_info.samples().map(s => s.number())
  guard direct_samples == parsed_samples else {
    fail(
      "sample mismatch for \{label}: direct=\{@debug.to_string(direct_samples)} parsed=\{@debug.to_string(parsed_samples)}",
    )
  }
  // 2. Metadata & layout parity
  guard direct_info.bpm() == parsed_info.bpm() else {
    fail(
      "bpm mismatch for \{label}: direct=\{direct_info.bpm()} parsed=\{parsed_info.bpm()}",
    )
  }
  guard direct_info.end() == parsed_info.end() else {
    fail("end mismatch for \{label}")
  }
  guard @read.is_song(direct.program) == @read.is_song(parsed.program) else {
    fail("is_song mismatch for \{label}")
  }
  let direct_parts = if @read.is_song(direct.program) {
    @read.occurrence_count(direct.program)
  } else {
    1
  }
  let parsed_parts = if @read.is_song(parsed.program) {
    @read.occurrence_count(parsed.program)
  } else {
    1
  }
  guard direct_parts == parsed_parts else {
    fail(
      "part count mismatch for \{label}: direct=\{direct_parts} parsed=\{parsed_parts}",
    )
  }
  // 3. Query parity across multiple cycles and a fractional window
  let windows : Array[(@time.Rational, @time.Rational)] = [
    (@time.Rational::from_int(0), @time.Rational::from_int(1)),
    (@time.Rational::from_int(1), @time.Rational::from_int(2)),
    (@time.Rational::from_int(2), @time.Rational::from_int(3)),
    (@time.Rational::from_int(3), @time.Rational::from_int(4)),
    (@time.Rational(1L, 4L), @time.Rational(3L, 4L)),
  ]
  let q_direct = @build.query_buffer()
  let q_parsed = @build.query_buffer()
  let bus_direct = @build.bus_reader()
  let bus_parsed = @build.bus_reader()
  let f_direct = @read.follower()
  let f_parsed = @read.follower()
  for part in 0..<direct_parts {
    let m_direct = @read.material(direct.program, part)
    let m_parsed = @read.material(parsed.program, part)
    let n_direct = @read.member_count(m_direct)
    let n_parsed = @read.member_count(m_parsed)
    guard n_direct == n_parsed else {
      fail(
        "member count mismatch for \{label} part \{part}: direct=\{n_direct} parsed=\{n_parsed}",
      )
    }
    for entry in 0..<n_direct {
      for win in windows {
        let (lo, hi) = win
        query_window(q_direct, direct, part, entry, lo, hi)
        query_window(q_parsed, parsed, part, entry, lo, hi)
        let rc_d = @build.row_count(q_direct)
        let rc_p = @build.row_count(q_parsed)
        guard rc_d == rc_p else {
          fail(
            "row count mismatch for \{label} part=\{part} entry=\{entry} at \{lo}..\{hi}: direct=\{rc_d} parsed=\{rc_p}",
          )
        }
        for i in 0..<rc_d {
          let rd = @build.row(q_direct, i)
          let rp = @build.row(q_parsed, i)
          guard @build.components(@build.row_start(rd)) ==
            @build.components(@build.row_start(rp)) &&
            @build.components(@build.row_finish(rd)) ==
            @build.components(@build.row_finish(rp)) &&
            @build.components(@build.row_lo(rd)) ==
            @build.components(@build.row_lo(rp)) &&
            @build.components(@build.row_hi(rd)) ==
            @build.components(@build.row_hi(rp)) else {
            fail(
              "span mismatch for \{label} part=\{part} entry=\{entry} row=\{i} at \{lo}..\{hi}",
            )
          }
          guard row_sound(rd, direct.words) == row_sound(rp, parsed.words) else {
            fail(
              "sound mismatch for \{label} part=\{part} entry=\{entry} row=\{i} at \{lo}..\{hi}",
            )
          }
          for key in score_controls {
            let vd = @build.control(q_direct, i, bus_direct, key).get()
            let vp = @build.control(q_parsed, i, bus_parsed, key).get()
            guard vd == vp else {
              fail(
                "control \{key} mismatch for \{label} part=\{part} entry=\{entry} row=\{i}: direct=\{@debug.to_string(vd)} parsed=\{@debug.to_string(vp)}",
              )
            }
          }
          @read.bind_follower(f_direct, q_direct, i, score_controls)
          @read.bind_follower(f_parsed, q_parsed, i, score_controls)
          for key in score_controls {
            guard @read.follows(f_direct, key) == @read.follows(f_parsed, key) else {
              fail(
                "follower binding \{key} mismatch for \{label} part=\{part} entry=\{entry} row=\{i}",
              )
            }
          }
        }
      }
    }
  }
  true
}

///|
test "property: parsed Mini patterns match direct compilation across CompiledExpr" {
  @qc.quick_check_fn_error(
    fn(case : ParityPatternCase) raise {
      let source = case.to_source()
      let catalog = @sound.Catalog::standard()
      let direct = PreparedScore::from_input(
        PlaybackInput::text(source, catalog~),
      )
      let parsed = PreparedScore::from_pattern(
        parse(source, catalog~),
        catalog~,
      )
      let ok = check_compiled_parity(direct, parsed, source)
      ok
      |> @qc.classify(case.leaf.has_clamped_euclid(), "clamped-euclid")
      |> @qc.classify(case.leaf.has_chord_range(), "chord-range")
      |> @qc.classify(
        case.ops.iter().any(op => op is VoiceSamples(_)) &&
        case.leaf.is_pitched(),
        "multi-voice-samples",
      )
      |> @qc.classify(
        case.ops.iter().any(op => op is SignalLpf),
        "signal-control",
      )
      |> @qc.classify(
        case.ops.iter().any(op => op is Slice(_, _)) && case.leaf.is_samples(),
        "slice",
      )
      |> @qc.classify(case.let_prefix, "let-binding")
    },
    max_success=120,
  )
}

///|
test "property: parsed Mini songs match direct compilation across CompiledExpr" {
  @qc.quick_check_fn_error(
    fn(case : ParitySongCase) raise {
      let (direct_source, parse_source) = case.to_sources()
      let catalog = @sound.Catalog::standard()
      let direct = PreparedScore::from_input(
        PlaybackInput::text(direct_source, catalog~),
      )
      let parsed = PreparedScore::from_song(
        parse_song(parse_source, catalog~),
        repeat=case.repeat,
        catalog~,
      )
      let ok = check_compiled_parity(direct, parsed, direct_source)
      ok
      |> @qc.classify(case.repeat, "repeating-song")
      |> @qc.classify(case.use_gap && case.section_b is Some(_), "explicit-gap")
      |> @qc.classify(case.let_prefix, "song-let-binding")
      |> @qc.classify(case.section_b is Some(_), "multi-section")
    },
    max_success=80,
  )
}
