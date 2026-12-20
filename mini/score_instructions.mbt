///|
fn[W] ScoreWriter::notation(
  self : ScoreWriter,
  counters : Map[String, Int32],
  syntax : NotationSyntax[W],
  word : (W, MiniSpan) -> Instruction,
) -> WrittenNode raise SourceProblem {
  // Zero pulses erase storage, not the ordinal of a later identical atom.
  fn discard(step : NotationStep[W], count : Int32) -> Unit {
    match step.body {
      Rest(_) => ignore(atom_name(counters, "rest", "~"))
      Word(w, span) => ignore(word(w, span))
      Group(group, _) =>
        for layer in group {
          for child in layer.steps.all() {
            discard(child, child.modifiers.length())
          }
        }
    }
    for i in 0..<count {
      if step.modifiers[i].kind is Euclid(None, ..) {
        ignore(atom_name(counters, "rest", "euclid"))
      }
    }
  }
  fn layers(
    items : Array[NotationLayer[W]],
  ) -> WrittenNode raise SourceProblem {
    fn step(s : NotationStep[W]) -> WrittenNode raise SourceProblem {
      // A zero-pulse rhythm replaces its entire operand. Walk inward first
      // so that no discarded subtree consumes storage.
      fn lower(count : Int32) -> WrittenNode raise SourceProblem {
        if count == 0 {
          return match s.body {
            Rest(span) =>
              self.emit(Silence(atom_name(counters, "rest", "~")), span.start)
            Word(w, span) => self.emit(word(w, span), span.start)
            Group(group, _) => layers(group)
          }
        }
        let modifier = s.modifiers[count - 1]
        let op : Instruction = match modifier.kind {
          Euclid(Some(rhythm), ..) => Euclid(lower(count - 1), rhythm)
          Euclid(None, ..) => {
            discard(s, count - 1)
            Silence(atom_name(counters, "rest", "euclid"))
          }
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
  self.write_expr_graph(score, origins=Some(origins), Map([]))
}

///|
fn ScoreWriter::write_expr_graph(
  self : ScoreWriter,
  score : ResolvedScore,
  origins~ : ScoreOrigins?,
  counters : Map[String, Int32],
) -> Map[Int32, WrittenNode] raise SourceProblem {
  let nodes : Map[Int32, WrittenNode] = Map([])
  fn name(kind : String, value : String) -> String {
    atom_name(counters, kind, value)
  }
  fn atom_id(pos : Int32) -> @identity.SourceAtomId? {
    origins.map(o => o.atoms[pos])
  }
  for i, expr in score.expressions {
    if !score.live[i] {
      continue
    }
    let at = expr.span.start
    let op : Instruction = match expr.node {
      Silence => Silence(name("silence", "~"))
      Sounds(syntax) => {
        let child = self.notation(counters, syntax, (sound, span) => {
          let id = name("sound", sound.name())
          match sound {
            Drum(drum) => Hit(drum, atom_id(span.start), id)
            Sample(sample) => Sample(sample, atom_id(span.start), id)
          }
        })
        match origins {
          Some(o) => Frame(child, o.frames[syntax.content.start])
          None => {
            nodes[i] = child
            continue
          }
        }
      }
      Notes(syntax) => {
        let child = self.notation(counters, syntax, (pitch, span) => {
          Note(pitch.midi, atom_id(span.start), name("note", pitch.text))
        })
        match origins {
          Some(o) => Frame(child, o.frames[syntax.content.start])
          None => {
            nodes[i] = child
            continue
          }
        }
      }
      Chords(syntax) => {
        let child = self.notation(counters, syntax, (chord, span) => {
          Chord(chord.notes, atom_id(span.start), name("chord", chord.name))
        })
        match origins {
          Some(o) => Frame(child, o.frames[syntax.content.start])
          None => {
            nodes[i] = child
            continue
          }
        }
      }
      Stack(children) => Stack(children.map(child => nodes[child.0]))
      Reference(binding, definition) =>
        match origins {
          Some(o) =>
            Reference(
              nodes[definition.body.0],
              o.references[at],
              name("binding", binding),
            )
          None => {
            nodes[i] = nodes[definition.body.0]
            continue
          }
        }
      Instruments(NoteExpr(base), syntax) =>
        Instruments(
          nodes[base.0],
          self.notation(counters, syntax, (v, _) => {
            Voice(v, name("instrument", v.name()))
          }),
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
              self.notation(counters, syntax, (index, _) => {
                SliceIndex(count, index, name("slice", "\{count}:\{index}"))
              }),
              count,
            )
          Control(key, Number(value)) => Scalar(base, key, value)
          Control(key, Steps(syntax)) =>
            Control(
              base,
              self.notation(counters, syntax, (n, _) => {
                Number(key, n.value, name("control", "\{key}:\{n.text}"))
              }),
              key,
            )
          Control(key, Signal(signal)) => {
            let atom = match (origins, signal.span) {
              (Some(o), Some(span)) => Some(o.atoms[span.start])
              _ => None
            }
            let provider = self.emit(
              Signal(
                key,
                signal,
                atom,
                name("signal", "\{key}:\{signal.signature()}"),
              ),
              signal.span.map(s => s.start).unwrap_or(at),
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
