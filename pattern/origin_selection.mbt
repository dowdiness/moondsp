///|
/// Choose events that pass through a definition or are written inline outside
/// all definitions. The latter does not include inline sounds inside a `let`.
pub(all) enum OriginSelection {
  Definition(@identity.DefinitionId)
  Inline
}

///|
fn OriginSelection::keeps(self : OriginSelection, origin : EventOrigin) -> Bool {
  match self {
    Inline => origin.bindings is End
    Definition(id) =>
      for path = origin.bindings {
        match path {
          End => break false
          Link(binding, rest) =>
            if binding.definition() == id {
              break true
            } else {
              continue rest
            }
        }
      }
  }
}

///|
fn[A] select_sourced(
  pat : Pat[ScopedValue[A, EventOrigin]],
  selection : OriginSelection,
) -> Pat[ScopedValue[A, EventOrigin]] {
  guard !(pat.body is Silence) else { return pat }
  let children = pat.transform_children(child => {
    select_sourced(child, selection)
  })
  make_pat(
    fn(arc, out) {
      let base = out.length()
      pat.query_into(arc, out)
      let mut write = base
      for i in base..<out.length() {
        let event = out[i]
        if selection.keeps(event.value.origin) {
          if write != i {
            out[write] = event
          }
          write += 1
        }
      }
      out.truncate(write)
    },
    pat.metadata.period,
    Opaque(children),
    pat.metadata.scope,
    "",
    repeat_period=pat.metadata.repeat_period,
  )
}

///|
fn[A : WithControls] select_compiled(
  sourced : Pat[ScopedValue[A, EventOrigin]],
  entries : Array[CompiledEntry[A, EventOrigin]],
  buses : Array[ControlBus],
  selection : OriginSelection,
) -> (
  Pat[A],
  Pat[ScopedValue[A, EventOrigin]],
  Array[CompiledEntry[A, EventOrigin]],
) {
  let filtered = select_sourced(sourced, selection)
  let pat = filtered
    .project_controls(buses)
    .address_entries(entries.map(entry => entry.key))
  let entries = entries.map(entry => {
    CompiledEntry(entry.key, select_sourced(entry.source, selection))
  })
  (pat, filtered, entries)
}

///|
/// Select from an already compiled pattern, preserving its entry layout,
/// clocks and controls. Selection takes place before dispatch, not in a mix.
/// The underlying query still runs, so the caller owns the additional
/// selection cost; this projection is intended for offline use.
pub fn[A : WithControls] TrackedPatternSnapshot::select_origins(
  self : TrackedPatternSnapshot[A],
  selection : OriginSelection,
) -> TrackedPatternSnapshot[A] {
  let (pat, sourced, entry_sourced) = select_compiled(
    self.sourced,
    self.entry_sourced,
    self.buses,
    selection,
  )
  { ..self, pat, sourced, entry_sourced, }
}

///|
/// Select from a looping pattern without changing its cycle periods.
/// As for `TrackedPatternSnapshot::select_origins`, the caller owns the
/// selection cost.
pub fn[A : WithControls] LoopingPattern::select_origins(
  self : LoopingPattern[A, EventOrigin],
  selection : OriginSelection,
) -> LoopingPattern[A, EventOrigin] {
  let original = self.playback
  let (pat, sourced, entry_sourced) = select_compiled(
    original.sourced,
    original.entry_sourced,
    original.buses,
    selection,
  )
  let selected = pat.entries()
  {
    playback: { ..original, pat, sourced, entry_sourced, scratch: [], },
    entries: self.entries.mapi((i, entry) => (selected[i], entry.1)),
  }
}
