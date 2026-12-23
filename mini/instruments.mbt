///|
/// A voice pattern that covers every step replaces the previous instrument.
/// A rest leaves the previous choice in place. A zero-pulse rhythm erases
/// its operand, even when that operand is a group.
priv enum Coverage {
  Silent
  Partial
  Continuous
}

///|
/// Visit possible words once in source order, without expanding repeats.
fn[W] NotationSyntax::coverage(
  self : NotationSyntax[W],
  visit : (W, MiniSpan) -> Unit,
) -> Coverage {
  fn scan(layers : Array[NotationLayer[W]]) -> Coverage {
    let mut any = false
    let mut full = false
    for layer in layers {
      let mut continuous = true
      for step in layer.steps.all() {
        if step.modifiers.any(m => m.kind is Euclid(None, ..)) {
          continuous = false
          continue
        }
        let body = match step.body {
          Rest(_) => Silent
          Word(word, span) => {
            visit(word, span)
            Continuous
          }
          Group(inner, _) => scan(inner)
        }
        if !(body is Silent) {
          any = true
        }
        if !(body is Continuous) ||
          step.modifiers.any(m => {
            match m.kind {
              Euclid(Some(rhythm), ..) => rhythm.pulses() < rhythm.steps()
              Degrade(..) => true
              Euclid(None, ..) | Slow(_) | Repeat(_) => false
            }
          }) {
          continuous = false
        }
      }
      if continuous {
        full = true
      }
    }
    if full {
      Continuous
    } else if any {
      Partial
    } else {
      Silent
    }
  }
  scan(self.layers)
}

///|
/// A word that chooses a sound. Keep its position so that sounds are listed as
/// the source writes them, even when the first use is in reverse.
priv struct SoundUse {
  at : Int32
  sound : @sound.Sound
}

///|
/// A cycle split can turn an attack into a continuation. Uniform
/// speed changes and repeated attacks preserve each note's first onset.
fn Timing::splits_cycles(self : Timing) -> Bool {
  match self {
    Iter(_) | LoopCycle(_) | Rev => true
    Fast(_) | Slow(_) | Ply(_) => false
  }
}

///|
/// Operations between a note and the point where its instrument is
/// heard. Each arm of an every expression has its own set of cycles.
priv enum NoteStep {
  Choose(NotationSyntax[@sound.Sound])
  Retime(Timing)
  Ordinary(@time.CycleCount)
  Variation(@time.CycleCount)
}

///|
/// The notation reader and onset merge are shared with playback. Apply
/// each assignment on its own clock, including earlier ones heard in gaps.
/// A complete repetition can span several cycles.
fn[T] lower_onset_notation(
  syntax : NotationSyntax[T],
  sound_of : (T) -> @sound.Sound,
  next_id~ : () -> @identity.PatternNodeId,
) -> @pattern.PatternDoc[SoundUse] raise SourceProblem {
  let tree = lower_notation_to_pattern_tree(syntax, (word, span) => SoundUse::{
    at: span.start,
    sound: sound_of(word),
  })
  tree.to_doc(next_id~) catch {
    error => raise lowering(error)
  }
}

///|
fn[W] sounds_at_onsets(
  words : NotationSyntax[W],
  steps : @list.List[NoteStep],
  sound_of : (W) -> @sound.Sound,
) -> Array[SoundUse]? raise SourceProblem {
  let mut next_id = 0
  fn fresh_id() -> @identity.PatternNodeId {
    let serial = next_id
    next_id = serial + 1
    @identity.PatternNodeId::generated(serial)
  }
  let mut doc = lower_onset_notation(words, sound_of, next_id=fresh_id)
  for step in steps {
    doc = match step {
      Choose(voices) => {
        let choices = lower_onset_notation(
          voices,
          sound => sound,
          next_id=fresh_id,
        )
        @pattern.PatternDoc::merge_values(
          id=fresh_id(),
          left=doc,
          right=choices,
          apply=(_, voice) => voice,
        ) catch {
          error => raise lowering(error)
        }
      }
      Retime(timing) =>
        try {
          match timing {
            Fast(factor) => doc.fast(id=fresh_id(), factor~)
            Slow(factor) => doc.slow(id=fresh_id(), factor~)
            Rev => doc.rev(id=fresh_id())
            Iter(cycles) => doc.iter(id=fresh_id(), cycles~)
            LoopCycle(span) => doc.loop_cycle(id=fresh_id(), span~)
            Ply(count) => doc.ply(id=fresh_id(), count~)
          }
        } catch {
          error => raise lowering(error)
        }
      Ordinary(n) | Variation(n) => {
        let rest = @pattern.PatternDoc::silence(id=fresh_id())
        try {
          if step is Ordinary(_) {
            doc.every(id=fresh_id(), n~, transformed=rest)
          } else {
            rest.every(id=fresh_id(), n~, transformed=doc)
          }
        } catch {
          error => raise lowering(error)
        }
      }
    }
  }
  doc.repeating_onsets(within=cost => {
    query_excess(cost, work_limit=CAPTURE_WORK_LIMIT) is None
  }) catch {
    error => raise lowering(error)
  }
}

///|
/// The `wanted` sounds that one phrase may play. A varying or unbounded phrase
/// may choose another one on a future pass. Collect candidates from the outside
/// in, stopping at the first assignment that covers every onset. Only a choice
/// between words or cycles needs the timing projection.
fn[W] phrase_sounds(
  words : NotationSyntax[W],
  steps : @list.List[NoteStep],
  sound_of : (W) -> @sound.Sound,
  wanted : (@sound.Sound) -> Bool,
  add : (SoundUse) -> Unit,
) -> Unit {
  let candidates = []
  fn consider(sound : @sound.Sound, span : MiniSpan) -> Unit {
    if wanted(sound) {
      candidates.push(SoundUse::{ at: span.start, sound, })
    }
  }
  let mut assigned = false
  let mut varies = false
  for step in steps.rev() {
    guard step is Choose(voices) else { continue }
    let mut count = 0
    let coverage = voices.coverage((voice, span) => {
      consider(voice, span)
      count += 1
    })
    if count > 1 || coverage is Partial {
      varies = true
    }
    if coverage is Continuous {
      assigned = true
      break
    }
  }
  let body = words.coverage((word, span) => {
    if !assigned {
      consider(sound_of(word), span)
    }
  })
  if body is Silent || candidates.is_empty() {
    return
  }
  if varies ||
    steps.any(step => {
      match step {
        Ordinary(_) | Variation(_) => true
        Retime(timing) => timing.splits_cycles()
        Choose(_) => false
      }
    }) {
    // This analysis can only narrow the candidates. If the complete
    // projection cannot be built, none of them can safely be dropped.
    let actual = sounds_at_onsets(words, steps, sound_of) catch { _ => None }
    if actual is Some(uses) {
      for each in uses {
        if wanted(each.sound) {
          add(each)
        }
      }
      return
    }
  }
  candidates.each(add)
}

///|
/// The `wanted` sounds that `roots` may play, in the order the source first
/// writes them. Walk each distinct use once. A phrase can be shared at different
/// gates or on different instruments. A solo also follows the path to the
/// selected reference so controls applied at its use still count.
fn sounds_played(
  node_of : (ExprId) -> ResolvedMiniExprNode,
  roots : Array[LayerUse],
  wanted : (@sound.Sound) -> Bool,
) -> Array[@sound.Sound] {
  let first : Map[Int32, SoundUse] = Map([])
  fn add(word : SoundUse) -> Unit {
    let key = word.sound.code()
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
      let selected = !(path.selection is Named(_)) && !(path.gate is Closed)
      match node_of(path.expr) {
        Silence => ()
        Sounds(words) =>
          if selected {
            phrase_sounds(words, steps, sound => sound, wanted, add)
          }
        Notes(words) =>
          if selected {
            phrase_sounds(words, steps, _ => @sound.default_sound, wanted, add)
          }
        Chords(words) =>
          if selected {
            phrase_sounds(words, steps, _ => @sound.default_sound, wanted, add)
          }
        Reference(name, def) => {
          let selection = match path.selection {
            Inline => continue
            Named(target) if name != target => path.selection
            Named(_) | All => All
          }
          pending.push({ ..path, expr: def.body, selection, })
        }
        Apply(_, Degrade(chance)) if chance.value() == 1.0 => ()
        Apply(child, Control(Common(Hold), _)) =>
          pending.push({ ..path, expr: child, gate: Held, })
        Apply(child, Control(Common(GateRatio), Number(0.0))) => {
          let gate = if path.gate is Held { Held } else { Closed }
          pending.push({ ..path, expr: child, gate, })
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
  walk(roots, @list.List([]))
  let ordered = first.values().collect()
  ordered.sort_by((a, b) => a.at.compare(b.at))
  ordered.map(word => word.sound)
}
