///|
/// Immutable lowered roots and source positions of a resolved Mini score,
/// with no parser state or mutable caches.
priv struct ScoreLayers {
  catalog : @sound.Catalog
  definitions : ArrayView[LiveDefinition]
  roots : Map[String?, @score.PatternExpr]
  leaf_pos : Map[@score.PatternExpr, Int32]
  voice_pos : Map[@score.PatternExpr, Array[Int32]]
}

///|
fn ScoreLayers::ScoreLayers(
  catalog : @sound.Catalog,
  definitions : Array[LiveDefinition],
  graph : LoweredGraph,
  body : PlayBody[ExprId],
  outline : Array[PartOutline],
) -> ScoreLayers {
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
/// Which sounds to keep as we walk through a reference. Once a named
/// phrase is reached, all its descendants belong to the selection.
#derive(Eq, Hash)
priv enum Selection {
  All
  Inline
  Named(String)
}

///|
fn is_silence(expr : @score.PatternExpr) -> Bool {
  expr.kind is Combine(Silence)
}

///|
/// Project a lowered `PatternExpr` onto a solo selection, collapsing unselected
/// subtrees to `Silence` while forwarding voice leaf positions onto rebuilt
/// `Instruments` nodes.
fn project_solo_expr(
  expr : @score.PatternExpr,
  selection : Selection,
  voice_pos : Map[@score.PatternExpr, Array[Int32]],
  rebuilt_voice_pos : Map[@score.PatternExpr, Array[Int32]],
  memo : Map[(@score.PatternExpr, Selection), @score.PatternExpr],
) -> @score.PatternExpr {
  if selection is All {
    return expr
  }
  let key = (expr, selection)
  if memo.get(key) is Some(cached) {
    return cached
  }
  let silence = @score.PatternExpr(Combine(Silence))
  let projected : @score.PatternExpr = match expr.kind {
    Play(_) | Chord(_, _) =>
      match selection {
        Named(_) => silence
        Inline | All => expr
      }
    Reference(_, child, label~) =>
      match selection {
        Inline => silence
        Named(target) if label != Some(target) =>
          project_solo_expr(
            child, selection, voice_pos, rebuilt_voice_pos, memo,
          )
        Named(_) | All => child
      }
    Combine(structure) => {
      let mapped = structure.map(child => {
        project_solo_expr(child, selection, voice_pos, rebuilt_voice_pos, memo)
      })
      if mapped.any_child(child => !is_silence(child)) {
        @score.PatternExpr(Combine(mapped))
      } else {
        silence
      }
    }
    Jux(base, changed) => {
      let left = project_solo_expr(
        base, selection, voice_pos, rebuilt_voice_pos, memo,
      )
      let right = project_solo_expr(
        changed, selection, voice_pos, rebuilt_voice_pos, memo,
      )
      if is_silence(left) && is_silence(right) {
        silence
      } else {
        @score.PatternExpr(Jux(left, right))
      }
    }
    Instruments(base, voices) => {
      let inner = project_solo_expr(
        base, selection, voice_pos, rebuilt_voice_pos, memo,
      )
      if is_silence(inner) {
        silence
      } else if physical_equal(inner, base) {
        expr
      } else {
        let rebuilt = @score.PatternExpr(Instruments(inner, voices))
        if voice_pos.get(expr) is Some(positions) {
          rebuilt_voice_pos[rebuilt] = positions
        }
        rebuilt
      }
    }
    Slice(base, indices, count) => {
      let inner = project_solo_expr(
        base, selection, voice_pos, rebuilt_voice_pos, memo,
      )
      if is_silence(inner) {
        silence
      } else {
        @score.PatternExpr(Slice(inner, indices, count))
      }
    }
    SetControl(base, control, value) => {
      let inner = project_solo_expr(
        base, selection, voice_pos, rebuilt_voice_pos, memo,
      )
      if is_silence(inner) {
        silence
      } else {
        @score.PatternExpr(SetControl(inner, control, value))
      }
    }
    ModulateControl(base, values, control) => {
      let inner = project_solo_expr(
        base, selection, voice_pos, rebuilt_voice_pos, memo,
      )
      if is_silence(inner) {
        silence
      } else {
        @score.PatternExpr(ModulateControl(inner, values, control))
      }
    }
  }
  memo[key] = projected
  projected
}

///|
/// Evaluate heard samples through `@score.PatternExpr::each_heard_sample_at`
/// (shared with `PreparedScore::from_pattern` / `from_song`), ordered by
/// earliest audible source position.
fn ScoreLayers::samples(
  self : ScoreLayers,
  selection : Selection,
  section? : String,
) -> ArrayView[@sound.Sample] {
  let first_at : Map[Int32, Int32] = Map([])
  let heard : Array[@sound.Sound] = []
  let rebuilt_voice_pos : Map[@score.PatternExpr, Array[Int32]] = Map([])
  let memo : Map[(@score.PatternExpr, Selection), @score.PatternExpr] = Map([])
  for scope, root in self.roots {
    guard section is None || section == scope else { continue }
    let projected = project_solo_expr(
      root,
      selection,
      self.voice_pos,
      rebuilt_voice_pos,
      memo,
    )
    projected.each_heard_sample_at(
      expr_pos=expr => self.leaf_pos.get(expr).unwrap_or(0),
      voice_pos=expr => {
        match rebuilt_voice_pos.get(expr) {
          Some(positions) => positions[:]
          None =>
            match self.voice_pos.get(expr) {
              Some(positions) => positions[:]
              None => []
            }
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
    Composed(_) => []
  }
}
