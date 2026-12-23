///|
/// The resolved score already shares definitions across their uses. Keep
/// only its nodes and the roots a solo can select, with no parser state.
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
/// An offline solo of a prepared Mini score. A named solo includes its
/// descendants wherever that name is used, but not siblings at the use sites.
/// The unnamed solo plays only events outside all named definitions.
pub struct Solo {
  priv definition : LiveDefinition?
  priv score : ScoreInfo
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
/// A selection belongs to one resolved score, including inline sounds.
pub fn Solo::belongs_to(self : Solo, score : ScoreInfo) -> Bool {
  physical_equal(self.score, score)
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
/// Solos for the `let` definitions used by the prepared score, in source order,
/// then the unnamed solo if the score also contains inline sounds.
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
      solos.push({ score: self, definition: Some(definition), uses: used, })
    }
  }
  if !solos.is_empty() && !inline_uses.is_empty() {
    solos.push({ score: self, definition: None, uses: inline_uses, })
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
/// Which sounds to keep as we walk through a reference. Once a named
/// phrase is reached, all its descendants belong to the selection.
#derive(Eq, Hash)
priv enum Selection {
  All
  Inline
  Named(String)
}

///|
#derive(Eq, Hash)
priv struct LayerUse {
  expr : ExprId
  selection : Selection
  gate : Gate
}

///|
fn ScoreLayers::samples(
  self : ScoreLayers,
  selection : Selection,
  section? : String,
) -> ArrayView[@sound.Sample] {
  let roots : Array[LayerUse] = []
  for scope, expr in self.roots {
    if section is None || section == scope {
      roots.push({ expr, selection, gate: Natural, })
    }
  }
  let sounds = sounds_played(id => self.nodes[id.0], roots, sound => {
    sound.source is Sample(_)
  })
  sounds.map(sound => own_sample(self.catalog, sound))[:]
}

///|
/// Waveforms the selected phrase can use, optionally in one section.
#internal(offline_rendering)
pub fn Solo::samples(
  self : Solo,
  section? : String,
) -> ArrayView[@sound.Sample] {
  let selection = match self.definition {
    None => Inline
    Some(binding) => Named(binding.name)
  }
  match self.score.sources {
    Mini(layers) => layers.samples(selection, section?)
    Composed(samples) => samples[:]
  }
}
