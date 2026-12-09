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
  input : @mini.PlaybackInput,
  name : String?,
  store : @moondsp.SampleStore,
  frames : Int64,
  spans~ : Array[SectionSpan] = [],
) -> (ReadOnlyArray[Float], OnsetCounts) raise RenderFailure {
  let p = player_with(store)
  let cue = p.cue(
    @player.Score::from_mini(input.solo_within(name, p.query_window())),
  ) catch {
    error => abort("solo of an admitted score was refused: \{error}")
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
  let input = @mini.PlaybackInput::text(text) catch {
    e => raise Unreadable(@check.UnreadableSource(e))
  }
  let layers = declarations.map(decl => {
    let (samples, onsets) = render_solo(
      input,
      Some(decl.name),
      store,
      frames,
      spans~,
    )
    summarize(decl.name, samples, onsets)
  })
  let (rest, rest_onsets) = render_solo(input, None, store, frames, spans~)
  if has_signal(rest) {
    layers.push(summarize("(rest)", rest, rest_onsets))
  }
  layers
}
