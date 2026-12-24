///|
/// The resolved score already shares definitions across their uses. Keep
/// only its nodes and the roots of its sections, with no parser state.
priv struct ScoreLayers {
  catalog : @sound.Catalog
  definitions : ArrayView[LiveDefinition]
  roots : Map[String?, ExprId]
  nodes : ReadOnlyArray[ResolvedMiniExprNode]
}

///|
fn ScoreLayers::ScoreLayers(
  catalog : @sound.Catalog,
  definitions : Array[LiveDefinition],
  expressions : Array[ResolvedMiniExpr],
  body : PlayBody[ExprId],
  outline : Array[PartOutline],
) -> ScoreLayers {
  let roots : Map[String?, ExprId] = Map([])
  match body {
    Pattern(id) => roots[None] = id
    Arrangement(song, _) =>
      for i, part in song.occurrences() {
        // Each Mini section has one root, including all its stacked layers.
        roots[Some(outline[i].section)] = part.section().layers()[0].content()
      }
  }
  {
    catalog,
    definitions: definitions[:],
    roots,
    nodes: [
      for expr in expressions => expr.node
    ],
  }
}

///|
/// One layer of a prepared Mini score. A named layer includes its descendants
/// wherever that name is used, but not siblings at the use sites. The unnamed
/// layer holds only events outside all named definitions.
pub struct Solo {
  priv definition : LiveDefinition?
  priv uses : Set[String?]
}

///|
pub fn Solo::name(self : Solo) -> String? {
  self.definition.map(definition => definition.name)
}

///|
pub fn Solo::definition(self : Solo) -> @identity.DefinitionId? {
  self.definition.map(definition => definition.id)
}

///|
/// Whether this `let` is referenced in the named section or standalone body,
/// irrespective of whether it generates onsets or sound there.
pub fn Solo::used_in(self : Solo, section? : String) -> Bool {
  self.uses.contains(section)
}

///|
/// `(serial, name)` pairs for every `let` definition in this score, in source order.
pub fn ScoreInfo::definitions(self : ScoreInfo) -> Array[(Int64, String)] {
  match self.sources {
    Mini(sources) =>
      [
        for def in sources.definitions => (def.id.serial(), def.name)
      ]
    Composed(_) => []
  }
}

///|
/// Layers for the `let` definitions used by the prepared score, in source order,
/// then the unnamed layer if the score also contains inline sounds.
pub fn ScoreInfo::solos(self : ScoreInfo) -> Array[Solo] {
  guard self.sources is Mini(sources) else { return [] }
  if sources.definitions.is_empty() {
    return []
  }
  let uses : Map[String, Set[String?]] = Map([])
  let inline_uses : Set[String?] = Set([])
  for section, root in sources.roots {
    let pending = [(root, true)]
    while pending.pop() is Some((id, inline)) {
      match sources.nodes[id.0] {
        Reference(name, def) =>
          if uses.get_or_init(name, () => Set([])).insert_and_check(section) {
            pending.push((def.body, false))
          }
        Notes(_) | Sounds(_) | Chords(_) =>
          if inline {
            inline_uses.insert(section)
          }
        Stack(children) =>
          for child in children {
            pending.push((child, inline))
          }
        // A variation uses the same references in its transformed branch.
        Apply(child, _) | Instruments(child, _) => pending.push((child, inline))
        Silence => ()
      }
    }
  }
  let solos : Array[Solo] = []
  for definition in sources.definitions {
    if uses.get(definition.name) is Some(used) {
      solos.push({ definition: Some(definition), uses: used, })
    }
  }
  if !solos.is_empty() && !inline_uses.is_empty() {
    solos.push({ definition: None, uses: inline_uses, })
  }
  solos
}

///|
/// Gate ratios multiply. A hold anywhere on the path supplies an explicit
/// duration, even for a closed gate.
#derive(Eq, Hash)
priv enum Gate {
  Natural
  Closed
  Held
}

///|
#derive(Eq, Hash)
priv struct LayerUse {
  expr : ExprId
  gate : Gate
}

///|
/// Waveforms the score can use, in source order. Walk each distinct use once.
/// A phrase can be shared at different gates or on different instruments.
fn ScoreLayers::samples(self : ScoreLayers) -> ArrayView[@sound.Sample] {
  let first : Map[Int32, SampleUse] = Map([])
  fn add(word : SampleUse) -> Unit {
    let key = word.sample.code()
    if first.get(key) is Some(previous) && previous.at <= word.at {
      return
    }
    first[key] = word
  }
  // All visits within this walk share the same note transformations.
  // A timing or instrument change starts a new walk. References, stacks
  // and controls can still share every visited definition.
  fn walk(pending : Array[LayerUse], steps : @list.List[NoteStep]) -> Unit {
    let visited : Set[LayerUse] = Set([])
    while pending.pop() is Some(path) {
      if !visited.insert_and_check(path) {
        continue
      }
      let audible = !(path.gate is Closed)
      match self.nodes[path.expr.0] {
        Silence => ()
        Sounds(words) =>
          if audible {
            phrase_samples(words, steps, sample_of, add)
          }
        Notes(words) =>
          if audible {
            phrase_samples(words, steps, _ => None, add)
          }
        Chords(words) =>
          if audible {
            phrase_samples(words, steps, _ => None, add)
          }
        Reference(_, def) => pending.push({ ..path, expr: def.body, })
        Apply(_, Degrade(chance)) if chance.value() == 1.0 => ()
        Apply(child, Control(Common(Hold), _)) =>
          pending.push({ expr: child, gate: Held, })
        Apply(child, Control(Common(GateRatio), Number(0.0))) => {
          let gate = if path.gate is Held { Held } else { Closed }
          pending.push({ expr: child, gate, })
        }
        Instruments(child, voices) =>
          walk([{ ..path, expr: child, }], @list.cons(Choose(voices), steps))
        Apply(child, Timing(timing)) if !steps.is_empty() ||
          timing.splits_cycles() =>
          walk([{ ..path, expr: child, }], @list.cons(Retime(timing), steps))
        Apply(child, Every(n, changed)) =>
          if n.count() == 1 {
            pending.push({ ..path, expr: changed, })
          } else {
            walk([{ ..path, expr: child, }], @list.cons(Ordinary(n), steps))
            walk([{ ..path, expr: changed, }], @list.cons(Variation(n), steps))
          }
        Apply(_, _) | Stack(_) as node =>
          node.each_child(child => pending.push({ ..path, expr: child, }))
      }
    }
  }
  let roots = [ for _, expr in self.roots => { expr, gate: Natural, } ]
  walk(roots, @list.List([]))
  let ordered = first.values().collect()
  ordered.sort_by((a, b) => a.at.compare(b.at))
  ordered.map(word => own_sample(self.catalog, word.sample))[:]
}
