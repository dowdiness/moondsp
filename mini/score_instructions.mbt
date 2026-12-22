///|
fn atom_name(
  counters : Map[String, Int32],
  kind : String,
  value : String,
  scope~ : String = "",
) -> String {
  let key = if scope == "" {
    "\{kind}:\{value}"
  } else {
    "\{scope}:\{kind}:\{value}"
  }
  let occurrence = counters.get(key).unwrap_or(0)
  counters[key] = occurrence + 1
  if scope == "" {
    "s:\{kind}:\{@identity.encode_name(value)}:\{occurrence}"
  } else {
    "s:\{kind}:\{@identity.encode_name(value)}:\{scope}:\{occurrence}"
  }
}

///|
fn[W] ScoreWriter::notation(
  self : ScoreWriter,
  syntax : NotationSyntax[W],
  word : (W, MiniSpan) -> Instruction,
  silence : (Int32) -> WrittenNode raise SourceProblem,
) -> WrittenNode raise SourceProblem {
  fn layers(
    items : Array[NotationLayer[W]],
  ) -> WrittenNode raise SourceProblem {
    fn step(s : NotationStep[W]) -> WrittenNode raise SourceProblem {
      // A zero-pulse rhythm replaces its entire operand. Walk inward first
      // so that no discarded subtree consumes storage.
      fn lower(count : Int32) -> WrittenNode raise SourceProblem {
        if count == 0 {
          return match s.body {
            Rest(span) => silence(span.start)
            Word(w, span) => self.emit(word(w, span), span.start)
            Group(group, _) => layers(group)
          }
        }
        let modifier = s.modifiers[count - 1]
        let op : Instruction = match modifier.kind {
          Euclid(Some(rhythm), ..) => Euclid(lower(count - 1), rhythm)
          Euclid(None, ..) => return silence(modifier.span.start)
          Repeat(n) => Fast(lower(count - 1), @pattern.TimeScale::whole(n))
          Slow(n) => Slow(lower(count - 1), @pattern.TimeScale::whole(n))
          Degrade(draw~) => Degrade(lower(count - 1), notation_drop, Some(draw))
        }
        self.emit(op, modifier.span.start)
      }
      lower(s.modifiers.length())
    }
    let nodes = items.map(layer => {
      match layer.steps {
        EqualSlots([only]) => step(only)
        EqualSlots(steps) =>
          self.emit(Sequence(steps.map(step)), layer.span.start)
        RelativeDurations(slots) =>
          self.emit(Weighted(slots.map(step)), layer.span.start)
      }
    })
    if nodes.length() == 1 {
      nodes[0]
    } else {
      self.emit(Stack(nodes), items[0].span.start)
    }
  }
  layers(syntax.layers)
}

///|
fn ScoreWriter::write_expressions(
  self : ScoreWriter,
  tracked : TrackedScore,
) -> Map[Int32, WrittenNode] raise SourceProblem {
  let { score, origins, } = tracked
  self.pair(origins.epoch.serial(), 0)
  self.write_expr_graph(score, origins, Map([]))
}

///|
fn ScoreWriter::write_expr_graph(
  self : ScoreWriter,
  score : ResolvedScore,
  origins : ScoreOrigins,
  counters : Map[String, Int32],
) -> Map[Int32, WrittenNode] raise SourceProblem {
  let nodes : Map[Int32, WrittenNode] = Map([])
  let mut shared_silence : WrittenNode? = None
  fn silence(at : Int32) -> WrittenNode raise SourceProblem {
    match shared_silence {
      Some(node) => node
      None => {
        let node = self.emit(Silence("s:silence"), at)
        shared_silence = Some(node)
        node
      }
    }
  }
  let scopes = compute_score_scopes(score.expressions, score.live)
  fn name(kind : String, value : String, pos : Int32) -> String {
    atom_name(counters, kind, value, scope=scopes.get(pos).unwrap_or(""))
  }
  fn atom_id(pos : Int32) -> @identity.SourceAtomId? {
    Some(origins.atoms[pos])
  }
  for i, expr in score.expressions {
    if !score.live[i] {
      continue
    }
    let at = expr.span.start
    if expr.node is Silence {
      nodes[i] = silence(at)
      continue
    }
    let op : Instruction = match expr.node {
      Silence => abort("unreachable")
      Sounds(syntax) => {
        let child = self.notation(
          syntax,
          (sound, span) => {
            let id = name("sound", sound.name(), span.start)
            match sound {
              Drum(drum) => Hit(drum, atom_id(span.start), id)
              Sample(sample) => Sample(sample, atom_id(span.start), id)
            }
          },
          silence,
        )
        Frame(child, origins.frames[syntax.content.start])
      }
      Notes(syntax) => {
        let child = self.notation(
          syntax,
          (pitch, span) => {
            Note(
              pitch.midi,
              atom_id(span.start),
              name("note", pitch.midi.to_string(), span.start),
            )
          },
          silence,
        )
        Frame(child, origins.frames[syntax.content.start])
      }
      Chords(syntax) => {
        let child = self.notation(
          syntax,
          (chord, span) => {
            Chord(
              chord.notes,
              atom_id(span.start),
              name(
                "chord",
                chord.notes.map(n => n.to_string()).join(":"),
                span.start,
              ),
            )
          },
          silence,
        )
        Frame(child, origins.frames[syntax.content.start])
      }
      Stack(children) => Stack(children.map(child => nodes[child.0]))
      Reference(binding, definition) =>
        Reference(
          nodes[definition.body.0],
          origins.references[at],
          atom_name(counters, "binding", binding),
        )
      Instruments(NoteExpr(base), syntax) =>
        Instruments(
          nodes[base.0],
          self.notation(
            syntax,
            (v, span) => Voice(v, name("instrument", v.name(), span.start)),
            silence,
          ),
        )
      Apply(id, transform) => {
        let base = nodes[id.0]
        match transform {
          Timing(timing) =>
            match timing {
              Fast(scale) => Fast(base, scale)
              Slow(scale) => Slow(base, scale)
              Rev => Rev(base)
              Iter(n) => Iter(base, n)
              Ply(n) => Ply(base, n)
            }
          Degrade(p) => Degrade(base, p, None)
          Every(n, changed) => Every(base, nodes[changed.0], n)
          Jux(changed) => Jux(base, nodes[changed.0])
          Slice(count, syntax) =>
            Slice(
              base,
              self.notation(
                syntax,
                (index, span) => {
                  SliceIndex(
                    count,
                    index,
                    name("slice", "\{count}:\{index}", span.start),
                  )
                },
                silence,
              ),
              count,
            )
          Control(key, Number(value)) => Scalar(base, key, value)
          Control(key, Steps(syntax)) =>
            Control(
              base,
              self.notation(
                syntax,
                (n, span) => {
                  Number(
                    key,
                    n.value,
                    name("control", "\{key}:\{n.value}", span.start),
                  )
                },
                silence,
              ),
              key,
            )
          Control(key, Signal(signal)) => {
            let sig_pos = signal.span.map(s => s.start).unwrap_or(at)
            let atom = signal.span.map(span => origins.atoms[span.start])
            let provider = self.emit(
              Signal(
                key,
                signal,
                atom,
                name("signal", "\{key}:\{signal.signature()}", sig_pos),
              ),
              sig_pos,
            )
            Control(base, provider, key)
          }
        }
      }
    }
    nodes[i] = self.emit(op, at)
  }
  nodes
}
