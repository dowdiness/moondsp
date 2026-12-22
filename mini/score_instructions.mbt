///|
fn fnv1a_hex(text : String) -> String {
  let mut hash : UInt32 = 2166136261U
  for ch in text {
    hash = (hash ^ ch.to_int().reinterpret_as_uint()) * 16777619U
  }
  hash.to_string(radix=36).pad_start(7, '0')
}

///|
fn[W] notation_layers_signature(
  layers : Array[NotationLayer[W]],
  word : (W) -> String,
) -> String {
  fn step_sig(s : NotationStep[W]) -> String {
    let mut erased = false
    let mods : Array[String] = []
    for m in s.modifiers {
      match m.kind {
        Euclid(None, ..) => erased = true
        Euclid(Some(r), ..) => mods.push("e:\{r}")
        Repeat(n) => mods.push("x\{n.count()}")
        Slow(n) => mods.push("/\{n.count()}")
        Degrade(..) => mods.push("?")
      }
    }
    if erased {
      return "~"
    }
    let body = match s.body {
      Rest(_) => "~"
      Word(w, _) => word(w)
      Group(inner, _) => notation_layers_signature(inner, word)
    }
    if mods.is_empty() {
      body
    } else {
      "\{body}[\{mods.join(",")}]"
    }
  }
  let parts = layers.map(layer => {
    match layer.steps {
      EqualSlots([only]) => step_sig(only)
      EqualSlots(steps) => "seq(\{steps.map(step_sig).join(",")})"
      RelativeDurations(slots) =>
        "wseq(\{slots.members().map(step_sig).join(",")})"
    }
  })
  if parts.length() == 1 {
    parts[0]
  } else {
    parts.sort()
    "stack(\{parts.join(",")})"
  }
}

///|
fn[W] notation_signature(
  syntax : NotationSyntax[W],
  word : (W) -> String,
) -> String {
  notation_layers_signature(syntax.layers, word)
}

///|
/// Compute a deterministic, part-level scope hash for every live expression.
/// Normalized literals in different enclosing parts (e.g. `note("C4")` vs
/// `note("60").fadeIn(4)`) receive distinct scopes so editing or reordering one
/// part never shifts occurrence numbers or IDs in an unrelated part.
fn compute_part_scopes(
  expressions : Array[ResolvedMiniExpr],
  live : FixedArray[Bool],
) -> Map[Int32, String] {
  let sigs : Map[Int32, String] = Map([])
  let has_non_stack_parent : FixedArray[Bool] = FixedArray::make(
    expressions.length(),
    false,
  )
  for i, expr in expressions {
    if !live[i] {
      continue
    }
    match expr.node {
      Silence => sigs[i] = "~"
      Sounds(syntax) =>
        sigs[i] = "snd:\{notation_signature(syntax, s => s.name())}"
      Notes(syntax) =>
        sigs[i] = "note:\{notation_signature(syntax, p => p.midi.to_string())}"
      Chords(syntax) =>
        sigs[i] = "chord:\{notation_signature(syntax, c => c.notes.map(n => n.to_string()).join(":"))}"
      Stack(_) => sigs[i] = "stack"
      Reference(name, _) => sigs[i] = "ref:\{name}"
      Instruments(NoteExpr(base), syntax) => {
        has_non_stack_parent[base.0] = true
        let b = sigs.get(base.0).unwrap_or("")
        sigs[i] = "\{b}|inst:\{notation_signature(syntax, v => v.name())}"
      }
      Apply(base, transform) => {
        has_non_stack_parent[base.0] = true
        let b = sigs.get(base.0).unwrap_or("")
        let tag = match transform {
          Timing(Fast(s)) => "fast:\{s.factor().num}:\{s.factor().den}"
          Timing(Slow(s)) => "slow:\{s.factor().num}:\{s.factor().den}"
          Timing(Rev) => "rev"
          Timing(Iter(n)) => "iter:\{n.count()}"
          Timing(Ply(n)) => "ply:\{n.value()}"
          Degrade(p) => "deg:\{p.value()}"
          Every(n, changed) => {
            has_non_stack_parent[changed.0] = true
            "every:\{n.count()}"
          }
          Jux(changed) => {
            has_non_stack_parent[changed.0] = true
            "jux"
          }
          Slice(count, _) => "slice:\{count}"
          Control(key, _) => "ctrl:\{key}"
        }
        sigs[i] = "\{b}|\{tag}"
      }
    }
  }
  let scopes : Map[Int32, String] = Map([])
  fn assign(idx : Int32, scope : String) -> Unit {
    if scopes.contains(idx) {
      return
    }
    scopes[idx] = scope
    match expressions[idx].node {
      Instruments(NoteExpr(base), _) => assign(base.0, scope)
      Apply(base, transform) => {
        assign(base.0, scope)
        match transform {
          Every(_, changed) | Jux(changed) => assign(changed.0, scope)
          _ => ()
        }
      }
      _ => ()
    }
  }
  for i = expressions.length() - 1; i >= 0; i = i - 1 {
    if !live[i] {
      continue
    }
    if expressions[i].node is Stack(_) {
      continue
    }
    if !has_non_stack_parent[i] && !scopes.contains(i) {
      assign(i, fnv1a_hex(sigs.get(i).unwrap_or("")))
    }
  }
  scopes
}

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
  let scopes = compute_part_scopes(score.expressions, score.live)
  fn atom_id(pos : Int32) -> @identity.SourceAtomId? {
    Some(origins.atoms[pos])
  }
  for i, expr in score.expressions {
    if !score.live[i] {
      continue
    }
    let part_scope = scopes.get(i).unwrap_or("")
    fn name(kind : String, value : String) -> String {
      atom_name(counters, kind, value, scope=part_scope)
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
            let id = name("sound", sound.name())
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
              name("note", pitch.midi.to_string()),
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
              name("chord", chord.notes.map(n => n.to_string()).join(":")),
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
            (v, _) => Voice(v, name("instrument", v.name())),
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
                (index, _) => {
                  SliceIndex(count, index, name("slice", "\{count}:\{index}"))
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
                (n, _) => {
                  Number(key, n.value, name("control", "\{key}:\{n.value}"))
                },
                silence,
              ),
              key,
            )
          Control(key, Signal(signal)) => {
            let atom = signal.span.map(span => origins.atoms[span.start])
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
