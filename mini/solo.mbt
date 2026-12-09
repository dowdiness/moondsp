///|
/// The authored dependencies of one pattern body or song section.
priv struct LayerScope {
  references : Array[String]
  mut inline_sound : Bool
}

///|
priv struct SoloSources {
  definitions : Array[LiveDefinition]
  dependencies : Map[String, Array[String]]
  scopes : Map[String?, LayerScope]
}

///|
/// An offline solo of a prepared Mini score. A named solo includes its
/// descendants wherever that name is used, but not siblings at the use sites.
/// The unnamed solo plays only events outside all named definitions.
pub struct Solo {
  name : String?
  selection : @pattern.OriginSelection
  priv uses : Map[String?, Bool]
}

///|
/// Whether this `let` is referenced in the named section or standalone body,
/// irrespective of whether it generates onsets or sound there.
pub fn Solo::used_in(self : Solo, section? : String) -> Bool {
  self.uses.contains(section)
}

///|
/// Solos for the `let` definitions used by the prepared score, in source order,
/// then the unnamed solo if the score also contains inline sounds.
pub fn Playable::solos(self : Playable) -> Array[Solo] {
  guard self.solo_sources is Some(sources) else { return [] }
  let uses : Map[String, Map[String?, Bool]] = Map([])
  let inline_uses : Map[String?, Bool] = Map([])
  let visited : Map[String?, Bool] = Map([])
  fn add_section(section : String?) {
    guard !visited.contains(section) else { return }
    visited[section] = true
    guard sources.scopes.get(section) is Some(scope) else { return }
    if scope.inline_sound {
      inline_uses[section] = true
    }
    let pending = scope.references.copy()
    while !pending.is_empty() {
      let name = pending.pop().unwrap()
      let used = uses.get_or_init(name, () => Map([]))
      if !used.contains(section) {
        used[section] = true
        for dependency in sources.dependencies[name] {
          pending.push(dependency)
        }
      }
    }
  }
  if self.outline.is_empty() {
    add_section(None)
  } else {
    for part in self.outline {
      add_section(Some(part.section))
    }
  }
  let solos : Array[Solo] = []
  for definition in sources.definitions {
    if uses.get(definition.name) is Some(used) {
      solos.push({
        name: Some(definition.name),
        selection: Definition(definition.id),
        uses: used,
      })
    }
  }
  if !solos.is_empty() && !inline_uses.is_empty() {
    solos.push({ name: None, selection: Inline, uses: inline_uses, })
  }
  solos
}
