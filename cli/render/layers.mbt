///|
/// The declarations to silence when soloing `target`: every declaration that
/// is neither `target`, a transitive dependency of `target`, nor a transitive
/// dependent of `target`.
fn muted_for_solo(
  declarations : Array[@mini.LetDeclaration],
  target : String,
) -> Array[@mini.LetDeclaration] {
  let by_name : Map[String, @mini.LetDeclaration] = Map([])
  let dependents : Map[String, Array[String]] = Map([])
  for decl in declarations {
    by_name[decl.name] = decl
    for ref_name in decl.references {
      match dependents.get(ref_name) {
        Some(list) => list.push(decl.name)
        None => dependents[ref_name] = [decl.name]
      }
    }
  }
  let keep : Map[String, Bool] = Map([])
  keep[target] = true
  // Keep transitive dependencies so target itself stays intact.
  let deps_queue = [target]
  while !deps_queue.is_empty() {
    let current = deps_queue.pop().unwrap()
    if by_name.get(current) is Some(decl) {
      for ref_name in decl.references {
        if !keep.contains(ref_name) {
          keep[ref_name] = true
          deps_queue.push(ref_name)
        }
      }
    }
  }
  // Keep transitive dependents so paths from the score body to target stay open.
  let anc_queue = [target]
  while !anc_queue.is_empty() {
    let current = anc_queue.pop().unwrap()
    if dependents.get(current) is Some(parents) {
      for parent in parents {
        if !keep.contains(parent) {
          keep[parent] = true
          anc_queue.push(parent)
        }
      }
    }
  }
  declarations.filter(d => !keep.contains(d.name))
}

///|
/// Rewrite `text` by replacing the parsed body range of each declaration in
/// `muted` with `silence()`.
fn silence_declarations(
  text : String,
  muted : Array[@mini.LetDeclaration],
) -> String {
  let out = StringBuilder()
  let mut at = 0
  for decl in muted.copy()..sort_by_key(d => d.body.start()) {
    out.write_stringview(text[at:decl.body.start()])
    out.write_string("silence()")
    at = decl.body.end()
  }
  out.write_stringview(text[at:])
  out.to_string()
}

///|
fn has_signal(samples : ReadOnlyArray[Float]) -> Bool {
  for x in samples {
    if x != 0.0 {
      return true
    }
  }
  false
}

///|
fn render_solo(
  source : String,
  store : @moondsp.SampleStore,
  frames : Int64,
  spans~ : Array[SectionSpan] = [],
) -> (ReadOnlyArray[Float], OnsetCounts) raise RenderFailure {
  let p = player_with(store)
  let verdict = @check.check(source, p) catch {
    error => raise Unreadable(error)
  }
  let cue = match verdict {
    Accepted(cue, ..) => cue
    Refused(refusal) =>
      abort(
        "silencing parsed let declarations was refused: \{refusal.message()}",
      )
  }
  play(p, cue, frames, spans~)
}

///|
fn solo_layers(
  text : String,
  declarations : Array[@mini.LetDeclaration],
  store : @moondsp.SampleStore,
  frames : Int64,
  spans~ : Array[SectionSpan],
) -> Array[Layer] raise RenderFailure {
  guard !declarations.is_empty() else { return [] }
  fn summarize(
    name : String,
    samples : ReadOnlyArray[Float],
    onsets : OnsetCounts,
  ) -> Layer {
    {
      name,
      stats: Stats::of(samples[:], onsets=onsets.total),
      sections: spans.mapi((i, s) => {
        Stats::of(samples[s.start * 2:s.end * 2], onsets=onsets.sections[i])
      }),
    }
  }
  let layers = declarations.map(decl => {
    let muted = muted_for_solo(declarations, decl.name)
    let (samples, onsets) = render_solo(
      silence_declarations(text, muted),
      store,
      frames,
      spans~,
    )
    summarize(decl.name, samples, onsets)
  })
  let (rest, rest_onsets) = render_solo(
    silence_declarations(text, declarations),
    store,
    frames,
    spans~,
  )
  if has_signal(rest) {
    layers.push(summarize("(rest)", rest, rest_onsets))
  }
  layers
}
