///|
fn music_pair(n : Int64) -> Array[Int32] {
  [n.to_int(), (n >> 32).to_int()]
}

///|
/// The words of a `Note` at `midi`, so that a chord ranks as its tones do.
fn MusicGraph::tone(
  self : MusicGraph,
  sound : @palette.Sound,
  midi : Int32,
) -> Int32 {
  self.add(
    @layout.TAG_NOTE,
    [sound.code()] + music_pair(midi.to_double().reinterpret_as_int64()),
    [],
  )
}

///|
fn MusicGraph::scaled(
  self : MusicGraph,
  id : Int32,
  scale : @pattern.TimeScale,
) -> Int32 {
  let rate = scale.factor
  self.add(
    @layout.TAG_FAST,
    music_pair(rate.numerator) + music_pair(rate.denominator),
    [id],
  )
}

///|
/// Reuse the value range, never the address, edge offsets or origins.
/// Normalize operations that have different notation but the same playback
/// signature. In particular the threshold alone loses probability bits. A
/// control of instruments that are not `playing` changes nothing.
fn MusicGraph::operation(
  self : MusicGraph,
  words : FixedArray[Int32],
  node : WrittenNode,
  children : Array[Int32],
  playing : InstrumentSet,
) -> Int32 {
  let start = node.offset + 4 + words[node.offset + 1]
  fn control(key : @score.ScoreControl, provider : Int32) -> Int32 {
    let keys = match key {
      Common(key) => [key.encode()]
      Declared({ owners, .. }) =>
        [
          for owner in owners if playing.contains(owner.0) => {
            owner.1.key.in_bank(owner.0.code()).encode()
          }
        ]
    }
    if keys.is_empty() {
      children[0]
    } else {
      self.add(@layout.TAG_CONTROL, keys, [children[0], provider])
    }
  }
  fn values() -> Array[Int32] {
    Array::makei(words[node.offset + 2], i => words[start + i])
  }
  match node.op {
    Frame(_, _) | Reference(_, _, _) | Given(_, _) => children[0]
    Stack(_) => self.overlay(children)
    Chord(sound, notes, _, _) =>
      self.overlay(notes.map(n => self.tone(sound, n)))
    Slow(_, scale) => self.scaled(children[0], scale.inverse())
    Euclid(_, _) => {
      let rest = self.add(@layout.TAG_SILENCE, [], [])
      let steps = Array::makei(words[node.offset + 2], i => {
        if words[start + i] == 1 {
          children[0]
        } else {
          rest
        }
      })
      self.add(@layout.TAG_SEQUENCE, [], steps)
    }
    Control(_, key, Fixed(value)) =>
      control(
        key,
        self.add(@layout.TAG_NUMBER, music_pair(value.reinterpret_as_int64()), []),
      )
    Control(_, key, Provider(_)) => control(key, children[1])
    Degrade(_, p, _) =>
      self.add(
        @layout.TAG_DEGRADE,
        [words[start]] + music_pair(p.value.reinterpret_as_int64()),
        children,
      )
    _ => self.add(words[node.offset], values(), children)
  }
}

///|
/// An opaque query consumes its operands whole. Such operands may be deeper
/// than the projection limit, so use an iterative postorder, once per node.
fn MusicGraph::complete(
  self : MusicGraph,
  words : FixedArray[Int32],
  root : WrittenNode,
) -> Int32 {
  let pending = [(root, false)]
  while pending.pop() is Some((node, ready)) {
    if self.whole.contains(node.offset) {
      continue
    }
    if node.summary.shape is Empty {
      self.whole[node.offset] = self.add(@layout.TAG_SILENCE, [], [])
      continue
    }
    let children = match node.op {
      Frame(c, _) | Reference(c, _, _) | Given(c, _) => [c]
      _ =>
        match node.address {
          Atom(_) => []
          Branch(_, edges) => edges
        }
    }
    if !ready && !children.is_empty() {
      pending.push((node, true))
      for child in children {
        pending.push((child, false))
      }
    } else {
      self.whole[node.offset] = self.operation(
        words,
        node,
        children.map(c => self.whole[c.offset]),
        every_instrument,
      )
    }
  }
  self.whole[root.offset]
}

///|
/// Project only the left operand of a merge. The provider is shared by
/// every projected member and retains its own complete timing structure. A
/// step may set controls of instruments that only other members play: those
/// are left out, so that an edit there does not restart this member.
fn MusicGraph::project(
  self : MusicGraph,
  words : FixedArray[Int32],
  leaf : WrittenNode,
  tone : Int32,
  path : Array[WrittenNode],
) -> Int32 {
  let mut id = match leaf.op {
    Chord(sound, notes, _, _) => self.tone(sound, notes[tone])
    _ => self.complete(words, leaf)
  }
  let playing = path.rev_fold(init=leaf.heard, (heard, node) => {
      match node.op {
        Instruments(_, later) => heard.replaced_by(later.heard)
        _ => heard
      }
    }).instruments
  for i = path.length() - 1; i >= 0; i = i - 1 {
    let node = path[i]
    let children = match node.op {
      Control(_, _, Provider(provider)) | Instruments(_, provider) =>
        [id, self.complete(words, provider)]
      _ => [id]
    }
    id = self.operation(words, node, children, playing)
  }
  id
}
