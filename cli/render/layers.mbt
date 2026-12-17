///|
fn OfflineRender::cue_solo(
  self : OfflineRender,
  solo : @mini.Solo,
  part? : @plan.PartRun,
) -> @player.Cue raise RenderFailure {
  let part = part.map(run => (run.part.id, run.repetition))
  guard self.cue.solo(solo, part?) is Some(cue) else {
    raise UncuedSolo(layer_name(solo.name()))
  }
  cue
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
  let performance = cue.player
  let skipped = cue.start_skipping_leading_silence(
    max_skip_frames=window.start.reinterpret_as_uint(),
  ) catch {
    error => raise RenderFailure::Start(error)
  }
  let size = performance.block_size()
  for block = skipped.to_int(); block < window.end; block = block + size {
    if performance.process(up_to=window.end - block) is Some(reason) {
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
  let silent = []
  for run in self.spec.silence_checks_for(solo) {
    let cue = self.cue_solo(solo, part=run)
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
    let (samples, onsets) = self.play(self.cue_solo(solo))
    let sections = layer_sections(self.spec, solo, samples, onsets)
    {
      definition: solo.name(),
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
      Pattern =>
        if layer.stats.leading_silence >= self.stats.frames - self.tail_frames {
          emit(name, None)
        }
      Song =>
        for run in layer.silent_parts {
          emit(name, Some(run))
        }
    }
  }
}
