///|
fn OfflineRender::play_solo(
  self : OfflineRender,
  solo : @mini.Solo,
) -> (ArrayView[Float], OnsetCounts) raise RenderFailure {
  // The projection still queries the original events, then filters them.
  // Only this offline renderer builds a score with that additional work.
  let tempo = self.spec.tempo
  let score = match self.spec.material {
    Loop(pattern) =>
      @player.Content::pattern(pattern.select_origins(solo.selection), tempo~)
    Song(song, repeat) =>
      @player.Content::song(
        song.map(content => content.select_origins(solo.selection)),
        tempo~,
        repeat~,
      )
  }
  self.play(self.cue_solo(score, solo))
}

///|
fn OfflineRender::cue_solo(
  self : OfflineRender,
  score : @player.Content,
  solo : @mini.Solo,
) -> @player.Cue raise RenderFailure {
  self.player.cue(score) catch {
    error => raise UncuedSolo(layer_name(solo.name), error)
  }
}

///|
fn layer_name(definition : String?) -> String {
  match definition {
    Some(name) => name
    None => "(rest)"
  }
}

///|
pub fn Layer::name(self : Layer) -> String {
  layer_name(self.definition)
}

///|
fn has_signal(
  cue : @player.Cue,
  window : @plan.FrameWindow,
) -> Bool raise RenderFailure {
  let (performance, skipped) = cue.start_skipping_leading_silence(
    max_skip_frames=window.start.reinterpret_as_uint(),
  ) catch {
    StartFaulted(reason) => raise Unplayable(reason)
  }
  let size = performance.block_size()
  for block = skipped.to_int(); block < window.end; block = block + size {
    if performance.process() is Some(reason) {
      raise Unplayable(reason)
    }
    let from = (window.start - block).max(0)
    let to = (window.end - block).min(size)
    let out = performance.output()
    let left = out.left()
    let right = out.right()
    for i in from..<to {
      if left[i].to_double().abs() > SILENCE ||
        right[i].to_double().abs() > SILENCE {
        return true
      }
    }
  }
  false
}

///|
fn OfflineRender::silent_parts(
  self : OfflineRender,
  solo : @mini.Solo,
) -> Array[@plan.PartRun] raise RenderFailure {
  let tempo = self.spec.tempo
  let silent = []
  for complete in self.spec.silence_checks_for(solo) {
    let run = complete.run
    let song = complete.occurrence
      .alone()
      .map(content => content.select_origins(solo.selection))
    let cue = self.cue_solo(@player.Content::song(song, tempo~), solo)
    if !has_signal(cue, run.window) {
      silent.push(run)
    }
  }
  silent
}

///|
fn OfflineRender::solo_layers(
  self : OfflineRender,
) -> Array[Layer] raise RenderFailure {
  self.spec.solos.map(solo => {
    let (samples, onsets) = self.play_solo(solo)
    let sections = layer_sections(self.spec, solo, samples, onsets)
    {
      definition: solo.name,
      stats: Stats::analyze(samples, onsets=onsets.total),
      sections: sections[:],
      silent_parts: self.silent_parts(solo),
    }
  })
}

///|
fn Rendering::each_silent_layer(
  self : Rendering,
  emit : (String, @plan.PartRun?) -> Unit,
) -> Unit {
  for layer in self.layers {
    guard layer.definition is Some(name) else { continue }
    match self.kind {
      Pattern => if layer.stats.peak <= SILENCE { emit(name, None) }
      Song =>
        for run in layer.silent_parts {
          emit(name, Some(run))
        }
    }
  }
}
