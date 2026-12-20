///|
/// Maximum recursion depth when lowering a programmatic `@score.Pattern`.
const PATTERN_EXPR_MAX_DEPTH : Int32 = 128

///|
priv enum DirectBody {
  Pattern(@score.PatternNode)
  Arrangement(@song.Song[@score.PatternNode], Bool)
}

///|
priv struct DirectScore {
  body : DirectBody
  catalog : @sound.Catalog
  info : ScoreInfo
}

///|
fn require_pattern_node(
  pattern : @score.Pattern,
) -> @score.PatternNode raise SourceProblem {
  guard pattern.expr() is Some(node) else {
    raise Mistake(
      0, "pattern built from an opaque snapshot cannot be compiled for live playback",
    )
  }
  node
}

///|
/// Validate catalog membership, finiteness, and construction limits while
/// collecting distinct samples in traversal order.
fn validate_and_collect_samples(
  node : @score.PatternNode,
  catalog : @sound.Catalog,
  seen : Set[Int32],
  samples : Array[@sound.Sample],
  visits : Ref[Int32],
  depth : Int32,
) -> Unit raise SourceProblem {
  guard depth <= PATTERN_EXPR_MAX_DEPTH else { raise OverLimit(Nesting(0)) }
  visits.val = add_visits(visits.val, 1)
  guard visits.val <= CONSTRUCTION_LIMIT else {
    raise OverLimit(ConstructionWork(0))
  }
  match node.expr {
    Silence | Sound(Hit(_)) => ()
    Sound(Play(sample, pitch~)) => {
      guard catalog.at(sample.number()) == Some(sample) else {
        raise Mistake(0, "unknown sample '\{sample.name()}'")
      }
      guard !pitch.is_nan() && !pitch.is_inf() else {
        raise Mistake(0, "pitch must be finite")
      }
      if seen.insert_and_check(sample.number()) {
        samples.push(sample)
      }
    }
    Sound(Note(instrument, pitch~)) => {
      guard catalog.instrument_at(instrument.number()) == Some(instrument) else {
        raise Mistake(0, "unknown instrument '\{instrument.name()}'")
      }
      guard !pitch.is_nan() && !pitch.is_inf() else {
        raise Mistake(0, "pitch must be finite")
      }
    }
    Sequence(children) | Stack(children) =>
      for child in children {
        validate_and_collect_samples(
          child,
          catalog,
          seen,
          samples,
          visits,
          depth + 1,
        )
      }
    Rev(child) | Fast(child, _) | Slow(child, _) | Control(child, _, _) =>
      validate_and_collect_samples(
        child,
        catalog,
        seen,
        samples,
        visits,
        depth + 1,
      )
    MiniSource(source, _) => {
      let resolved = resolve_score(source, catalog~)
      for sample in resolved.info.samples() {
        if seen.insert_and_check(sample.number()) {
          samples.push(sample)
        }
      }
    }
  }
}

///|
fn prepare_direct_pattern(
  pattern : @score.Pattern,
  catalog : @sound.Catalog,
) -> DirectScore raise SourceProblem {
  let node = require_pattern_node(pattern)
  let seen : Set[Int32] = Set([])
  let samples : Array[@sound.Sample] = []
  let visits = Ref(0)
  validate_and_collect_samples(node, catalog, seen, samples, visits, 0)
  {
    body: Pattern(node),
    catalog,
    info: {
      layout: Loop,
      bpm: DEFAULT_BPM,
      delay: DelayConfig::default(),
      master: MasterConfig::default(),
      outline: [],
      sources: Direct(samples),
      warnings: [],
    },
  }
}

///|
fn prepare_direct_song(
  song : @song.Song[@score.Pattern],
  repeat : Bool,
  catalog : @sound.Catalog,
) -> DirectScore raise SourceProblem {
  let expr_song = song.map(require_pattern_node)
  let seen : Set[Int32] = Set([])
  let samples : Array[@sound.Sample] = []
  let visits = Ref(0)
  let visited_sections : Array[@song.Section[@score.PatternNode]] = []
  let outline : Array[PartOutline] = []
  for occurrence in expr_song.occurrences() {
    let section = occurrence.section()
    if !visited_sections.iter().any(s => same_section_body(s, section)) {
      visited_sections.push(section)
      for layer in section.layers() {
        validate_and_collect_samples(
          layer.content(),
          catalog,
          seen,
          samples,
          visits,
          0,
        )
      }
    }
    outline.push({
      id: occurrence.id(),
      name: occurrence.id().value(),
      section: section.id().value(),
      span: occurrence.span(),
    })
  }
  {
    body: Arrangement(expr_song, repeat),
    catalog,
    info: {
      layout: Song(expr_song.duration(), repeat~),
      bpm: expr_song.bpm().unwrap_or(DEFAULT_BPM),
      delay: DelayConfig::default(),
      master: MasterConfig::default(),
      outline,
      sources: Direct(samples),
      warnings: [],
    },
  }
}

///|
fn ScoreWriter::write_pattern_node(
  self : ScoreWriter,
  node : @score.PatternNode,
  catalog : @sound.Catalog,
  counters : Map[String, Int32],
) -> WrittenNode raise SourceProblem {
  fn name(kind : String, value : String) -> String {
    atom_name(counters, kind, value)
  }
  match node.expr {
    Silence => self.emit(Silence(name("silence", "~")), 0)
    Sound(Hit(drum)) =>
      self.emit(Hit(drum, None, name("sound", drum.name())), 0)
    Sound(Play(sample, pitch~)) =>
      if pitch == sample.root_pitch().midi() {
        self.emit(Sample(sample, None, name("sound", sample.name())), 0)
      } else {
        let note = self.emit(Note(pitch, None, name("note", "\{pitch}")), 0)
        let voice = self.emit(
          Voice(Sample(sample), name("instrument", sample.name())),
          0,
        )
        self.emit(Instruments(note, voice), 0)
      }
    Sound(Note(instrument, pitch~)) => {
      let note = self.emit(Note(pitch, None, name("note", "\{pitch}")), 0)
      if instrument == @sound.Instrument::default() {
        note
      } else {
        let voice = self.emit(
          Voice(Instrument(instrument), name("instrument", instrument.name())),
          0,
        )
        self.emit(Instruments(note, voice), 0)
      }
    }
    Sequence(children) =>
      self.emit(
        Sequence(
          children.map(c => self.write_pattern_node(c, catalog, counters)),
        ),
        0,
      )
    Stack(children) =>
      self.emit(
        Stack(children.map(c => self.write_pattern_node(c, catalog, counters))),
        0,
      )
    Rev(child) =>
      self.emit(Rev(self.write_pattern_node(child, catalog, counters)), 0)
    Fast(child, scale) =>
      self.emit(
        Fast(self.write_pattern_node(child, catalog, counters), scale),
        0,
      )
    Slow(child, scale) =>
      self.emit(
        Slow(self.write_pattern_node(child, catalog, counters), scale),
        0,
      )
    Control(child, key, value) =>
      self.emit(
        Scalar(self.write_pattern_node(child, catalog, counters), key, value),
        0,
      )
    MiniSource(source, _) => {
      let resolved = resolve_score(source, catalog~)
      let nodes = self.write_expr_graph(resolved, origins=None, counters)
      match resolved.body {
        Pattern(root) => nodes[root.0]
        Arrangement(_, _) => raise Mistake(0, "expected a pattern expression")
      }
    }
  }
}

///|
fn ScoreWriter::write_direct(
  self : ScoreWriter,
  direct : DirectScore,
) -> MusicGraph? raise SourceProblem {
  self.write_header(direct.info, 0)
  // No text source epoch for programmatic scores.
  self.pair(0L, 0)
  let counters : Map[String, Int32] = Map([])
  let remaining = Ref(SLOT_MEMBER_LIMIT)
  match direct.body {
    Pattern(node) => {
      let root = self.write_pattern_node(node, direct.catalog, counters)
      check_projection_node(root, 0, 0, remaining)
      Some(self.project_loop(root, 0))
    }
    Arrangement(song, repeat) => {
      self.project_arrangement_with(
        song,
        repeat,
        section => {
          let layers = section.layers()
          if layers.length() == 1 {
            self.write_pattern_node(
              layers[0].content(),
              direct.catalog,
              counters,
            )
          } else {
            self.emit(
              Stack(
                layers.map(layer => {
                  self.write_pattern_node(
                    layer.content(),
                    direct.catalog,
                    counters,
                  )
                }),
              ),
              0,
            )
          }
        },
        root => check_projection_node(root, 1, 0, remaining),
        0,
      )
      None
    }
  }
}
