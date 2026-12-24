///|
/// Immutable lowered roots and source positions of a resolved Mini score,
/// with no parser state or mutable caches.
priv struct MiniSources {
  catalog : @sound.Catalog
  definitions : ArrayView[LiveDefinition]
  roots : Map[String?, @score.PatternExpr]
  leaf_pos : Map[@score.PatternExpr, Int32]
  voice_pos : Map[@score.PatternExpr, Array[Int32]]
}

///|
fn MiniSources::MiniSources(
  catalog : @sound.Catalog,
  definitions : Array[LiveDefinition],
  graph : LoweredGraph,
  body : PlayBody[ExprId],
  outline : Array[PartOutline],
) -> MiniSources {
  let roots : Map[String?, @score.PatternExpr] = Map([])
  match body {
    Pattern(id) => roots[None] = graph.nodes[id.0]
    Arrangement(song, _) =>
      for i, part in song.occurrences() {
        // Each Mini section has one root, including all its stacked layers.
        let id = part.section().layers()[0].content()
        roots[Some(outline[i].section)] = graph.nodes[id.0]
      }
  }
  let leaf_pos : Map[@score.PatternExpr, Int32] = Map([])
  for expr, span in graph.leaf_spans {
    leaf_pos[expr] = span.start
  }
  {
    catalog,
    definitions: definitions[:],
    roots,
    leaf_pos,
    voice_pos: graph.voice_spans,
  }
}

///|
/// One layer of a prepared Mini score. A named layer includes its descendants
/// wherever that name is used, but not siblings at the use sites. The unnamed
/// layer holds only events outside all named definitions.
pub struct ScoreLayer {
  priv definition : LiveDefinition?
  priv uses : Set[String?]
}

///|
pub fn ScoreLayer::name(self : ScoreLayer) -> String? {
  self.definition.map(definition => definition.name)
}

///|
pub fn ScoreLayer::definition(self : ScoreLayer) -> @identity.DefinitionId? {
  self.definition.map(definition => definition.id)
}

///|
/// Whether this `let` is referenced in the named section or standalone body,
/// irrespective of whether it generates onsets or sound there.
pub fn ScoreLayer::used_in(self : ScoreLayer, section? : String) -> Bool {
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
pub fn ScoreInfo::layers(self : ScoreInfo) -> Array[ScoreLayer] {
  guard self.sources is Mini(sources) else { return [] }
  if sources.definitions.is_empty() {
    return []
  }
  let uses : Map[String, Set[String?]] = Map([])
  let inline_uses : Set[String?] = Set([])
  for section, root in sources.roots {
    let seen : Set[(@score.PatternExpr, Bool)] = Set([])
    let pending = [(root, true)]
    while pending.pop() is Some((expr, inline)) {
      guard seen.insert_and_check((expr, inline)) else { continue }
      match expr.kind {
        Reference(_, child, label=Some(name)) => {
          ignore(
            uses.get_or_init(name, () => Set([])).insert_and_check(section),
          )
          pending.push((child, false))
        }
        Reference(_, child, label=None) => pending.push((child, inline))
        Play(_) | Chord(_, _) => if inline { inline_uses.insert(section) }
        Combine(structure) =>
          structure.each_child(child => pending.push((child, inline)))
        Jux(base, changed) => {
          pending.push((base, inline))
          pending.push((changed, inline))
        }
        Instruments(base, _)
        | Slice(base, _, _)
        | SetControl(base, _, _)
        | ModulateControl(base, _, _) => pending.push((base, inline))
      }
    }
  }
  let layers : Array[ScoreLayer] = []
  for definition in sources.definitions {
    if uses.get(definition.name) is Some(used) {
      layers.push({ definition: Some(definition), uses: used, })
    }
  }
  if !layers.is_empty() && !inline_uses.is_empty() {
    layers.push({ definition: None, uses: inline_uses, })
  }
  layers
}

///|
/// Evaluate heard samples through `@score.PatternExpr::each_heard_sample_at`
/// (shared with `PreparedScore::from_pattern` / `from_song`), ordered by
/// earliest audible source position.
fn MiniSources::samples(self : MiniSources) -> ArrayView[@sound.Sample] {
  let first_at : Map[Int32, Int32] = Map([])
  let heard : Array[@sound.Sound] = []
  for _, root in self.roots {
    root.each_heard_sample_at(
      expr_pos=expr => self.leaf_pos.get(expr).unwrap_or(0),
      voice_pos=expr => {
        match self.voice_pos.get(expr) {
          Some(positions) => positions[:]
          None => []
        }
      },
      (sound, pos) => {
        match first_at.get(sound.slot) {
          Some(prev) if prev <= pos => ()
          Some(_) => first_at[sound.slot] = pos
          None => {
            first_at[sound.slot] = pos
            heard.push(sound)
          }
        }
      },
    )
  }
  heard.sort_by((a, b) => {
    let pos_a = first_at.get(a.slot).unwrap_or(0)
    let pos_b = first_at.get(b.slot).unwrap_or(0)
    match pos_a.compare(pos_b) {
      0 => a.slot.compare(b.slot)
      other => other
    }
  })
  heard.map(sound => own_sample(self.catalog, sound))[:]
}
