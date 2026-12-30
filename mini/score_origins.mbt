///|
priv struct ReferenceOrigin {
  reference : @identity.ReferenceId
  binding : @identity.ReferenceBindingId
  definition : @identity.DefinitionId
}

///|
/// Offsets join the syntax and witnesses of this one frozen input. Only the
/// identities, never the offsets, carry across edits.
priv struct ScoreOrigins {
  epoch : @identity.SourceEpoch
  atoms : Map[Int32, @identity.SourceAtomId]
  frames : Map[Int32, @identity.SourceFrameId]
  references : Map[Int32, ReferenceOrigin]
}

///|
fn SourceMap::resolve_origins(
  self : SourceMap,
  expressions : Array[ResolvedMiniExpr],
) -> ScoreOrigins raise SourceProblem {
  let atoms = Map::from_iter(self.read_atoms().map(a => (a.span.start, a)))
  let frames = Map::from_iter(self.literals.iter().map(f => (f.span.start, f)))
  let references = Map::from_iter(
    self.references.iter().map(r => (r.span.start, r)),
  )
  let definitions = Map::from_iter(
    self.definitions.iter().map(d => (d.span.start, d)),
  )
  let result : ScoreOrigins = {
    epoch: self.epoch,
    atoms: {},
    frames: {},
    references: {},
  }
  fn atom(kind : String, span : MiniSpan) -> Unit raise SourceProblem {
    guard atoms.get(span.start) is Some(a) &&
      a.kind == kind &&
      a.span.end == span.end else {
      raise Internal("source atom witness missing for \{kind} at \{span.start}")
    }
    result.atoms[span.start] = a.id
  }
  fn frame(span : MiniSpan) -> Unit raise SourceProblem {
    guard frames.get(span.start) is Some(f) && f.span.end == span.end else {
      raise Internal("missing source-frame identity at \{span.start}")
    }
    result.frames[span.start] = f.id
  }
  for expr in expressions {
    match expr.node {
      Sounds(syntax) => {
        frame(syntax.content)
        syntax.each_word((_, span) => atom("sound", span))
      }
      Notes(syntax) => {
        frame(syntax.content)
        syntax.each_word((_, span) => atom("note", span))
      }
      Chords(syntax) => {
        frame(syntax.content)
        syntax.each_word((_, span) => atom("chord", span))
      }
      Apply(_, Control(_, Signal(signal))) =>
        if signal.span is Some(span) {
          atom("signal", span)
        }
      Apply(_, Effect(call)) => atom("effect", call.span)
      Reference(_, definition) => {
        let span = expr.span
        let name = definition.name_span
        guard references.get(span.start) is Some(r) && r.span.end == span.end else {
          raise Internal("missing exact reference witness at \{span.start}")
        }
        let (binding, target) = match r.binding {
          Bound(binding, target) => (binding, target)
          Unresolved(reason) => {
            let message = match reason {
              UndefinedName => "undefined target"
              DuplicateName => "duplicate target"
              OpaqueScope => "opaque preceding scope"
            }
            raise Internal("exact reference at \{span.start}: \{message}")
          }
        }
        guard definitions.get(name.start) is Some(d) &&
          d.span.end == name.end &&
          d.id == target else {
          raise Internal("missing exact definition witness at \{name.start}")
        }
        result.references[span.start] = {
          reference: r.id,
          binding,
          definition: target,
        }
      }
      Silence | Stack(_) | Apply(_, _) | Instruments(_, _) => ()
    }
  }
  result
}
