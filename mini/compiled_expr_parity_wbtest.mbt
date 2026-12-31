///|
/// Every variant of `@score.PatternExpr`, mirrored here so that adding a new
/// variant to `@score.PatternExpr` fails compilation of this parity suite
/// until it is covered, and runtime coverage can verify all 28 variants ran.
#derive(Eq, Hash, Debug)
priv enum CompiledExprKind {
  KSilence
  KSample
  KInstrument
  KChord
  KVoiceInstrument
  KVoiceSample
  KNumber
  KSliceIndex
  KPulse
  KSignal
  KSequence
  KStack
  KWeighted
  KTurns
  KRev
  KFast
  KSlow
  KShift
  KIter
  KLoopCycle
  KScramble
  KPly
  KEuclid
  KDegrade
  KEvery
  KJux
  KInstruments
  KSlice
  KStruct
  KScalar
  KControlPattern
}

///|
let all_compiled_expr_kinds : Array[CompiledExprKind] = [
  KSilence,
  KSample,
  KInstrument,
  KChord,
  KVoiceInstrument,
  KVoiceSample,
  KNumber,
  KSliceIndex,
  KPulse,
  KSignal,
  KSequence,
  KStack,
  KWeighted,
  KTurns,
  KRev,
  KFast,
  KSlow,
  KShift,
  KIter,
  KLoopCycle,
  KScramble,
  KPly,
  KEuclid,
  KDegrade,
  KEvery,
  KJux,
  KInstruments,
  KSlice,
  KStruct,
  KScalar,
  KControlPattern,
]

///|
fn[N] record_pattern_structure_kinds(
  structure : @score.PatternStructure[N],
  seen : Set[CompiledExprKind],
  record_child : (N) -> Unit,
) -> Unit {
  let kind : CompiledExprKind = match structure {
    Silence => KSilence
    Sequence(_) => KSequence
    Stack(_) => KStack
    Weighted(_) => KWeighted
    Turns(_) => KTurns
    Reverse(_) => KRev
    Fast(_, _) => KFast
    Slow(_, _) => KSlow
    Shift(_, _) => KShift
    Iter(_, _) => KIter
    LoopCycle(_, _) => KLoopCycle
    Scramble(_, _) => KScramble
    Ply(_, _) => KPly
    Euclid(_, _) => KEuclid
    Degrade(_, _, _) => KDegrade
    Every(_, _, _) => KEvery
  }
  seen.insert(kind)
  structure.each_child(record_child)
}

///|
fn[L] record_pattern_tree_kinds(
  tree : @score.PatternTree[L],
  seen : Set[CompiledExprKind],
  record_leaf : (L) -> Unit,
) -> Unit {
  match tree {
    Leaf(leaf) => record_leaf(leaf)
    Combine(structure) =>
      record_pattern_structure_kinds(structure, seen, child => {
        record_pattern_tree_kinds(child, seen, record_leaf)
      })
  }
}

///|
fn record_pattern_node_kinds(
  expr : @score.PatternExpr,
  seen : Set[CompiledExprKind],
) -> Unit {
  match expr.kind {
    Combine(structure) =>
      record_pattern_structure_kinds(structure, seen, child => {
        record_pattern_node_kinds(child, seen)
      })
    Reference(_, child, ..) => record_pattern_node_kinds(child, seen)
    Play(note) =>
      seen.insert(
        match note.sound.kind {
          Instrument => KInstrument
          Sample => KSample
        },
      )
    Chord(_, _) => seen.insert(KChord)
    Jux(left, right) => {
      seen.insert(KJux)
      record_pattern_node_kinds(left, seen)
      record_pattern_node_kinds(right, seen)
    }
    Instruments(left, right) => {
      seen.insert(KInstruments)
      record_pattern_node_kinds(left, seen)
      record_pattern_tree_kinds(right, seen, leaf => {
        match leaf.kind {
          Instrument => seen.insert(KVoiceInstrument)
          Sample => seen.insert(KVoiceSample)
        }
      })
    }
    Retrigger(left, Slice(right, _)) => {
      seen.insert(KSlice)
      record_pattern_node_kinds(left, seen)
      record_pattern_tree_kinds(right, seen, _ => seen.insert(KSliceIndex))
    }
    Retrigger(left, Struct(right)) => {
      seen.insert(KStruct)
      record_pattern_node_kinds(left, seen)
      record_pattern_tree_kinds(right, seen, _ => seen.insert(KPulse))
    }
    Control(left, _, right) => {
      match right {
        Leaf(Value(_)) => seen.insert(KScalar)
        _ => {
          seen.insert(KControlPattern)
          record_pattern_tree_kinds(right, seen, leaf => {
            match leaf {
              Value(_) => seen.insert(KNumber)
              Signal(_, ..) => seen.insert(KSignal)
            }
          })
        }
      }
      record_pattern_node_kinds(left, seen)
    }
  }
}

///|
#derive(Debug)
priv suberror ParityMismatch {
  SampleMismatch(
    source~ : String,
    direct~ : Array[Int32],
    parsed~ : Array[Int32],
  )
  MetadataMismatch(source~ : String, field~ : String)
  LayoutMismatch(source~ : String, detail~ : String)
  AdmissionMismatch(source~ : String, direct~ : String, parsed~ : String)
  SpanMismatch(source~ : String, part~ : Int32, entry~ : Int32, row~ : Int32)
  SoundMismatch(source~ : String, part~ : Int32, entry~ : Int32, row~ : Int32)
  ControlMismatch(
    source~ : String,
    key~ : @control.Control,
    direct~ : Double?,
    parsed~ : Double?,
  )
  FollowerMismatch(source~ : String, key~ : @control.Control)
}

///|
#derive(Debug)
priv struct SmallFactor(Int32)

///|
impl @cqc.Arbitrary for SmallFactor with fn arbitrary(size, rs) {
  SmallFactor(@cqc.int_range(2, 3, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for SmallFactor with fn shrink(self) {
  if self.0 > 2 {
    [SmallFactor(2)].iter()
  } else {
    Iter::empty()
  }
}

///|
#derive(Debug)
priv struct SectionCycles(Int32)

///|
impl @cqc.Arbitrary for SectionCycles with fn arbitrary(size, rs) {
  SectionCycles(@cqc.int_range(1, 2, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for SectionCycles with fn shrink(self) {
  if self.0 > 1 {
    [SectionCycles(1)].iter()
  } else {
    Iter::empty()
  }
}

///|
#derive(Debug)
priv struct ParityBpm(Int32?)

///|
impl @cqc.Arbitrary for ParityBpm with fn arbitrary(size, rs) {
  ParityBpm(@cqc.elements([None, Some(96), Some(120)]).run(size, rs))
}

///|
impl @cqc.Shrink for ParityBpm with fn shrink(self) {
  match self.0 {
    Some(_) => [ParityBpm(None)].iter()
    None => Iter::empty()
  }
}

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
  Fast(SmallFactor)
  Slow(SmallFactor)
  Late(String)
  Early(String)
  Rev
  Iter(SmallFactor)
  LoopCycle(Int32, Int32)
  Scramble(Int32, Double, Int32)
  Ply
  Paren
  EveryRev(SmallFactor)
  EveryFast(SmallFactor)
  JuxRev
  OffRev(String)
  SuperimposeRev
  DegradeBy
  VoiceSamples(String)
  VoiceInstrument(String)
  ScalarGain
  ScalarPan
  ScalarGate
  PatternGain
  SignalLpf
  Slice(Int32, String)
  Struct(String)
  Cat(Int32)
}

///|
#derive(Debug)
priv struct ParityOpList(Array[ParityOp])

///|
#derive(Debug, Arbitrary, Shrink)
priv struct ParityPatternCase {
  let_prefix : Bool
  leaf : ParityLeaf
  ops : ParityOpList
  stacked_layer : ParityLeaf?
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct ParitySongCase {
  bpm : ParityBpm
  repeat : Bool
  let_prefix : Bool
  section_a_cycles : SectionCycles
  section_a : ParityPatternCase
  section_b : (SectionCycles, ParityPatternCase)?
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
fn gen_tokens(pool : Array[String]) -> @cqc.Generator[Array[String]] {
  @cqc.int_range(1, 3, inclusive=true).flat_map(count => {
    @cqc.elements(pool).array_with_size(count)
  })
}

///|
impl @cqc.Arbitrary for ParityLeaf with fn arbitrary(size, rs) {
  @cqc.frequency([
    (1, gen_tokens(drum_tokens).map(items => ParityLeaf::Drums(items))),
    (1, gen_tokens(sample_tokens).map(items => ParityLeaf::Samples(items))),
    (1, gen_tokens(note_tokens).map(items => ParityLeaf::Notes(items))),
    (
      1,
      @cqc.elements(chord_specs).map(spec => {
        ParityLeaf::Chord(spec.0, spec.1, spec.2)
      }),
    ),
  ]).run(size, rs)
}

///|
impl @cqc.Shrink for ParityLeaf with fn shrink(self) {
  match self {
    Drums([first, _, ..]) => [ParityLeaf::Drums([first])].iter()
    Samples([first, _, ..]) => [ParityLeaf::Samples([first])].iter()
    Notes([first, _, ..]) => [ParityLeaf::Notes([first])].iter()
    Chord(sym, Some(_), spacing) =>
      [ParityLeaf::Chord(sym, None, spacing)].iter()
    Chord(sym, range, Some(_)) => [ParityLeaf::Chord(sym, range, None)].iter()
    _ => Iter::empty()
  }
}

///|
impl @cqc.Arbitrary for ParityOp with fn arbitrary(size, rs) {
  let factor : @cqc.Generator[SmallFactor] = @cqc.spawn()
  @cqc.frequency([
    (1, factor.map(n => ParityOp::Fast(n))),
    (1, factor.map(n => ParityOp::Slow(n))),
    (
      1,
      @cqc.elements([
        ParityOp::Late("1/8"),
        ParityOp::Late("0.25"),
        ParityOp::Late("-1/4"),
        ParityOp::Late("1/3"),
      ]),
    ),
    (
      1,
      @cqc.elements([
        ParityOp::Early("1/8"),
        ParityOp::Early("0.25"),
        ParityOp::Early("-1/3"),
      ]),
    ),
    (1, @cqc.pure(ParityOp::Rev)),
    (1, factor.map(n => ParityOp::Iter(n))),
    (
      1,
      @cqc.elements([
        ParityOp::LoopCycle(0, 1),
        ParityOp::LoopCycle(1, 2),
        ParityOp::LoopCycle(3, 1),
      ]),
    ),
    (
      1,
      @cqc.elements([
        ParityOp::Scramble(4, 1.0, 0),
        ParityOp::Scramble(4, 0.5, 0),
        ParityOp::Scramble(3, 0.5, 2),
      ]),
    ),
    (1, @cqc.pure(ParityOp::Ply)),
    (1, @cqc.pure(ParityOp::Paren)),
    (2, @cqc.elements([ParityOp::Cat(1), ParityOp::Cat(3)])),
    (1, factor.map(n => ParityOp::EveryRev(n))),
    (1, factor.map(n => ParityOp::EveryFast(n))),
    (1, @cqc.pure(ParityOp::JuxRev)),
    (1, @cqc.elements([ParityOp::OffRev("1/8"), ParityOp::OffRev("0.25")])),
    (1, @cqc.pure(ParityOp::SuperimposeRev)),
    (1, @cqc.pure(ParityOp::DegradeBy)),
    (3, @cqc.elements(voice_sample_patterns).map(v => VoiceSamples(v))),
    (2, @cqc.elements(voice_instruments).map(v => VoiceInstrument(v))),
    (1, @cqc.pure(ScalarGain)),
    (1, @cqc.pure(ScalarPan)),
    (1, @cqc.pure(ScalarGate)),
    (1, @cqc.pure(PatternGain)),
    (1, @cqc.pure(SignalLpf)),
    (3, @cqc.pure(Slice(4, "0 2 1 3"))),
    (
      3,
      @cqc.elements([Struct("t ~ t [t f]"), Struct("t(3,8)"), Struct("1 0 x ~")]),
    ),
  ]).run(size, rs)
}

///|
impl @cqc.Shrink for ParityOp with fn shrink(self) {
  match self {
    Fast(n) => @cqc.Shrink::shrink(n).map(f => Fast(f))
    Slow(n) => @cqc.Shrink::shrink(n).map(f => Slow(f))
    Iter(n) => @cqc.Shrink::shrink(n).map(f => Iter(f))
    EveryRev(n) => @cqc.Shrink::shrink(n).map(f => EveryRev(f))
    EveryFast(n) => @cqc.Shrink::shrink(n).map(f => EveryFast(f))
    _ => Iter::empty()
  }
}

///|
impl @cqc.Arbitrary for ParityOpList with fn arbitrary(size, rs) {
  let op : @cqc.Generator[ParityOp] = @cqc.spawn()
  @cqc.int_range(0, 3, inclusive=true)
  .flat_map(count => op.array_with_size(count))
  .map(ops => ParityOpList(ops))
  .run(size, rs)
}

///|
impl @cqc.Shrink for ParityOpList with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).map(ops => ParityOpList(ops))
}

///|
fn ParityLeaf::is_pitched(self : ParityLeaf) -> Bool {
  self is (Notes(_) | Chord(_, _, _))
}

///|
fn ParityLeaf::is_samples(self : ParityLeaf) -> Bool {
  self is Samples(_)
}

///|
fn ParityLeaf::to_expr(self : ParityLeaf) -> String {
  match self {
    Drums(items) | Samples(items) => "s(\"\{items.join(" ")}\")"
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
fn apply_parity_op(
  expr : String,
  op : ParityOp,
  is_pitched : Bool,
  is_samples : Bool,
) -> String {
  match op {
    Fast(n) => "\{expr}.fast(\{n.0})"
    Slow(n) => "\{expr}.slow(\{n.0})"
    Late(offset) => "\{expr}.late(\{offset})"
    Early(offset) => "\{expr}.early(\{offset})"
    Rev => "\{expr}.rev()"
    Iter(n) => "\{expr}.iter(\{n.0})"
    LoopCycle(start, cycles) =>
      if cycles == 1 {
        "\{expr}.loopCycle(\{start})"
      } else {
        "\{expr}.loopCycle(\{start}, \{cycles})"
      }
    Scramble(slots, p, seed) =>
      if p == 1.0 && seed == 0 {
        "\{expr}.scramble(\{slots})"
      } else if seed == 0 {
        "\{expr}.scramble(\{slots}, \{p})"
      } else {
        "\{expr}.scramble(\{slots}, \{p}, \{seed})"
      }
    Ply => "\{expr}.ply(2)"
    Paren => "(\{expr})"
    Cat(cycles) => "cat(\{cycles}, \{expr}, note(\"<G4 A4@2>\").gain(0.5))"
    EveryRev(n) => "\{expr}.every(\{n.0}, rev())"
    EveryFast(n) => "\{expr}.every(\{n.0}, fast(2))"
    JuxRev => "\{expr}.jux(rev())"
    OffRev(offset) => "\{expr}.off(\{offset}, rev())"
    SuperimposeRev => "\{expr}.superimpose(rev())"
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
    Struct(rhythm) => "\{expr}.struct(\"\{rhythm}\")"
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
  for op in self.ops.0 {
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
  if self.bpm.0 is Some(b) {
    args.push("bpm(\{b})")
  }
  args.push("section(\"a\", \{self.section_a_cycles.0}, \{body_a})")
  if self.section_b is Some((cycles_b, pat_b)) {
    args.push("section(\"b\", \{cycles_b.0}, \{pat_b.to_inline_expr()})")
  }
  args.push("part(\"p1\", \"a\")")
  if self.section_b is Some(_) {
    if self.use_gap {
      args.push("part(\"p2\", \"b\", \{self.section_a_cycles.0 + 1})")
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
  prepared : @song.Song,
) -> (CompiledScore, @song.SongInfo) raise SourceProblem {
  let window = calibrated_window()
  let hz = 48000
  let compiled = compile_song_for_test(prepared, window, hz, uniform_pools())
  (compiled, prepared.info())
}

///|
fn check_compiled_parity(
  direct_prepared : @song.Song,
  parsed_prepared : @song.Song,
  source : String,
) -> Bool raise ParityMismatch {
  let direct_res : Result[(CompiledScore, @song.SongInfo), SourceProblem] = Ok(
    compile_prepared_to_score(direct_prepared),
  ) catch {
    e => Err(e)
  }
  let parsed_res : Result[(CompiledScore, @song.SongInfo), SourceProblem] = Ok(
    compile_prepared_to_score(parsed_prepared),
  ) catch {
    e => Err(e)
  }
  let ((direct, direct_info), (parsed, parsed_info)) = match
    (direct_res, parsed_res) {
    (Ok(d), Ok(p)) => (d, p)
    (Err(OverLimit(_)), Err(OverLimit(_))) => return true
    (Err(e1), Err(e2)) =>
      raise AdmissionMismatch(
        source~,
        direct=e1.to_string(),
        parsed=e2.to_string(),
      )
    (Ok(_), Err(e)) =>
      raise AdmissionMismatch(source~, direct="ok", parsed=e.to_string())
    (Err(e), Ok(_)) =>
      raise AdmissionMismatch(source~, direct=e.to_string(), parsed="ok")
  }
  let direct_samples = direct_info.samples[:].map(s => s.sound.slot)
  let parsed_samples = parsed_info.samples[:].map(s => s.sound.slot)
  direct_samples.sort()
  parsed_samples.sort()
  guard direct_samples == parsed_samples else {
    raise SampleMismatch(source~, direct=direct_samples, parsed=parsed_samples)
  }
  guard direct_info.bpm == parsed_info.bpm else {
    raise MetadataMismatch(source~, field="bpm")
  }
  guard direct_info.end() == parsed_info.end() else {
    raise MetadataMismatch(source~, field="end")
  }
  guard @read.is_song(direct.program) == @read.is_song(parsed.program) else {
    raise LayoutMismatch(source~, detail="is_song")
  }
  let direct_parts = if @read.is_song(direct.program) {
    @read.part_count(direct.program)
  } else {
    1
  }
  let parsed_parts = if @read.is_song(parsed.program) {
    @read.part_count(parsed.program)
  } else {
    1
  }
  guard direct_parts == parsed_parts else {
    raise LayoutMismatch(
      source~,
      detail="parts \{direct_parts} != \{parsed_parts}",
    )
  }
  let windows : Array[(@time.Rational, @time.Rational)] = [
    (@time.Rational::from_int(0), @time.Rational::from_int(1)),
    (@time.Rational::from_int(1), @time.Rational::from_int(2)),
    (@time.Rational::from_int(2), @time.Rational::from_int(3)),
    (@time.Rational::from_int(3), @time.Rational::from_int(4)),
    (@time.Rational(1L, 4L), @time.Rational(3L, 4L)),
  ]
  let q_direct = @build.query_buffer()
  let q_parsed = @build.query_buffer()
  let bus_direct = @build.control_reader()
  let bus_parsed = @build.control_reader()
  let f_direct = @read.follower()
  let f_parsed = @read.follower()
  for part in 0..<direct_parts {
    let n_direct = @read.member_count(@read.part_content(direct.program, part))
    let n_parsed = @read.member_count(@read.part_content(parsed.program, part))
    guard n_direct == n_parsed else {
      raise LayoutMismatch(
        source~,
        detail="part \{part} members \{n_direct} != \{n_parsed}",
      )
    }
    for entry in 0..<n_direct {
      for win in windows {
        let (lo, hi) = win
        query_window(q_direct, direct, part, entry, lo, hi)
        query_window(q_parsed, parsed, part, entry, lo, hi)
        let rc_d = @build.note_count(q_direct)
        let rc_p = @build.note_count(q_parsed)
        guard rc_d == rc_p else {
          raise LayoutMismatch(
            source~,
            detail="part \{part} entry \{entry} rows \{rc_d} != \{rc_p}",
          )
        }
        for i in 0..<rc_d {
          let rd = @build.note(q_direct, i)
          let rp = @build.note(q_parsed, i)
          guard @build.components(@build.note_starts(rd)) ==
            @build.components(@build.note_starts(rp)) &&
            @build.components(@build.note_ends(rd)) ==
            @build.components(@build.note_ends(rp)) &&
            @build.components(@build.note_seen_from(rd)) ==
            @build.components(@build.note_seen_from(rp)) &&
            @build.components(@build.note_seen_until(rd)) ==
            @build.components(@build.note_seen_until(rp)) else {
            raise SpanMismatch(source~, part~, entry~, row=i)
          }
          guard row_note(rd, direct.words) == row_note(rp, parsed.words) else {
            raise SoundMismatch(source~, part~, entry~, row=i)
          }
          for key in score_controls {
            let vd = test_read_control(q_direct, i, bus_direct, key).get()
            let vp = test_read_control(q_parsed, i, bus_parsed, key).get()
            guard vd == vp else {
              raise ControlMismatch(source~, key~, direct=vd, parsed=vp)
            }
          }
          @read.follow_note(f_direct, q_direct, i, score_controls)
          @read.follow_note(f_parsed, q_parsed, i, score_controls)
          for key in score_controls {
            guard @read.follows(f_direct, key) == @read.follows(f_parsed, key) else {
              raise FollowerMismatch(source~, key~)
            }
          }
        }
      }
    }
  }
  true
}

///|
#derive(Debug)
priv struct EuclidBoundaryCase {
  expr_kind : String
  atom : String
  pulses : Int32
  steps : Int32
  rotation : Int32
  in_song : Bool
}

///|
impl @feat.Enumerable for EuclidBoundaryCase with fn enumerate() {
  let cases : Array[EuclidBoundaryCase] = []
  for pair in [("s", "bd"), ("s", "burst"), ("note", "C4")] {
    let (expr_kind, atom) = pair
    for pulses in [0, 1, 3, 4, 5] {
      for steps in [1, 2, 4] {
        for rotation in [0, 1, 4] {
          for in_song in [false, true] {
            cases.push({ expr_kind, atom, pulses, steps, rotation, in_song, })
          }
        }
      }
    }
  }
  @feat.finite(@list.List(cases))
}

///|
#derive(Debug)
priv struct SampleSelectionBoundaryCase {
  notes : String
  voices : String
  in_song : Bool
}

///|
impl @feat.Enumerable for SampleSelectionBoundaryCase with fn enumerate() {
  let cases : Array[SampleSelectionBoundaryCase] = []
  for notes in ["C4", "C4 E4", "C4 E4 G4", "~"] {
    for
      voices in ["burst", "burst piano_c4", "ping piano_c4", "burst ~ piano_c4"] {
      for in_song in [false, true] {
        cases.push({ notes, voices, in_song, })
      }
    }
  }
  @feat.finite(@list.List(cases))
}

///|
test "feat: exhaustive euclidean rhythm boundaries match direct compilation" {
  let catalog = @palette.Catalog::standard()
  @feat.small_check_error(
    (c : EuclidBoundaryCase) => {
      let body = "\{c.expr_kind}(\"\{c.atom}(\{c.pulses},\{c.steps},\{c.rotation})\")"
      if c.in_song {
        let source = "song(section(\"a\", 1, \{body}), part(\"p\", \"a\"))"
        check_compiled_parity(
          PlaybackInput::text(source, catalog~).to_song(),
          @song.from_timeline(parse_song(source, catalog~), catalog~),
          source,
        )
      } else {
        check_compiled_parity(
          PlaybackInput::text(body, catalog~).to_song(),
          @song.from_pattern(parse(body, catalog~), catalog~),
          body,
        )
      }
    },
    max_size=270,
  )
}

///|
test "feat: exhaustive heard-only sample selection boundaries match direct compilation" {
  let catalog = @palette.Catalog::standard()
  @feat.small_check_error(
    (c : SampleSelectionBoundaryCase) => {
      let body = "note(\"\{c.notes}\").s(\"\{c.voices}\")"
      if c.in_song {
        let source = "song(section(\"a\", 1, \{body}), part(\"p\", \"a\"))"
        check_compiled_parity(
          PlaybackInput::text(source, catalog~).to_song(),
          @song.from_timeline(parse_song(source, catalog~), catalog~),
          source,
        )
      } else {
        check_compiled_parity(
          PlaybackInput::text(body, catalog~).to_song(),
          @song.from_pattern(parse(body, catalog~), catalog~),
          body,
        )
      }
    },
    max_size=32,
  )
}

///|
test "property: parsed Mini patterns match direct compilation across all 26 CompiledExpr variants" {
  let seen : Set[CompiledExprKind] = Set([])
  let catalog = @palette.Catalog::standard()
  @qc.quick_check_fn_error(
    fn(case : ParityPatternCase) raise {
      let source = case.to_source()
      let direct = PlaybackInput::text(source, catalog~).to_song()
      let pattern = parse(source, catalog~)
      record_pattern_node_kinds(pattern.expr(), seen)
      let parsed = @song.from_pattern(pattern, catalog~)
      check_compiled_parity(direct, parsed, source)
      |> @qc.counterexample(source)
      |> @qc.classify(case.leaf.has_clamped_euclid(), "clamped-euclid")
      |> @qc.classify(case.leaf is Chord(_, Some(_), _), "chord-range")
      |> @qc.classify(
        case.ops.0.iter().any(op => op is VoiceSamples(_)) &&
        case.leaf.is_pitched(),
        "multi-voice-samples",
      )
      |> @qc.classify(
        case.ops.0.iter().any(op => op is SignalLpf),
        "signal-control",
      )
      |> @qc.classify(
        case.ops.0.iter().any(op => op is Slice(_, _)) && case.leaf.is_samples(),
        "slice",
      )
      |> @qc.classify(case.let_prefix, "let-binding")
    },
    max_success=140,
  )
  let missing = all_compiled_expr_kinds.filter(kind => !seen.contains(kind))
  assert_eq(missing, [])
}

///|
test "property: parsed Mini songs match direct compilation across CompiledExpr" {
  let catalog = @palette.Catalog::standard()
  @qc.quick_check_fn_error(
    fn(case : ParitySongCase) raise {
      let (direct_source, parse_source) = case.to_sources()
      let direct = PlaybackInput::text(direct_source, catalog~).to_song()
      let parsed = @song.from_timeline(
        parse_song(parse_source, catalog~),
        repeat=case.repeat,
        catalog~,
      )
      check_compiled_parity(direct, parsed, direct_source)
      |> @qc.counterexample(direct_source)
      |> @qc.classify(case.repeat, "repeating-song")
      |> @qc.classify(case.use_gap && case.section_b is Some(_), "explicit-gap")
      |> @qc.classify(case.let_prefix, "song-let-binding")
      |> @qc.classify(case.section_b is Some(_), "multi-section")
    },
    max_success=80,
  )
}

///|
test "composed parsed Mini patterns keep only heard required samples" {
  let catalog = @palette.Catalog::standard()
  let phrase = parse("note(\"C4\").s(\"burst piano_c4\")", catalog~)
  let cases : Array[(String, @score.Pattern)] = [
    ("raw", phrase),
    ("gain", phrase.gain(0.5)),
    ("stack_hit", phrase + @score.sound("bd")),
    ("fast", phrase.fast(2)),
    ("slow", phrase.slow(2)),
    ("rev", phrase.reverse()),
    ("sequence", @score.sequence([phrase, @score.rest()])),
    ("stack", @score.stack([phrase, @score.note(60.0)])),
  ]
  for entry in cases {
    let (label, pattern) = entry
    let prepared = @song.from_pattern(pattern, catalog~)
    let names = prepared.info().samples[:].map(sample => sample.sound.name())
    assert_eq(names, ["burst"], msg=label)
  }
}

///|
test ".struct and .ply direct vs parsed compilation parity" {
  let catalog = @palette.Catalog::standard()
  let sources = [
    "note(\"C4 E4 G4\").struct(\"t ~ t -\").ply(2)", "note(\"C4 E4 G4\").ply(2).struct(\"t ~ t -\")",
    "chord(\"C Am\").slow(2).struct(\"t - - t - - t -\").ply(2)", "note(\"C4 E4 G4\").struct(\"t(3,8)\").rev().ply(2)",
  ]
  for source in sources {
    let direct = PlaybackInput::text(source, catalog~).to_song()
    let parsed = @song.from_pattern(parse(source, catalog~), catalog~)
    assert_true(check_compiled_parity(direct, parsed, source), msg=source)
  }
}
