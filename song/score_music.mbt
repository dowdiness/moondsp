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
    Note,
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
  self.add(Fast, music_pair(rate.numerator) + music_pair(rate.denominator), [id])
}

///|
/// Reuse the value range, never the address, edge offsets or origins.
/// Normalize operations that have different notation but the same playback
/// signature. In particular the threshold alone loses probability bits. A
/// control of instruments that are not `playing` changes nothing.
fn MusicGraph::operation(
  self : MusicGraph,
  image : @layout.ScoreImage,
  node : WrittenNode,
  children : Array[Int32],
  playing : InstrumentSet,
) -> Int32 {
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
      self.add(Control, keys, [children[0], provider])
    }
  }
  match node.op {
    Frame(_, _) | Reference(_, _, _) | Given(_, _) => children[0]
    Stack(_) => self.overlay(children)
    Chord(sound, notes, _, _) =>
      self.overlay(notes.map(n => self.tone(sound, n)))
    Slow(_, scale) => self.scaled(children[0], scale.inverse())
    Euclid(_, rhythm) => {
      let rest = self.add(Silence, [], [])
      let steps = Array::makei(rhythm.steps(), i => {
        if rhythm[i] {
          children[0]
        } else {
          rest
        }
      })
      self.add(Sequence, [], steps)
    }
    Control(_, key, Fixed(value)) =>
      control(
        key,
        self.add(Number, music_pair(value.reinterpret_as_int64()), []),
      )
    Control(_, key, Provider(_)) => control(key, children[1])
    Degrade(_, p, _) =>
      self.add(
        Degrade,
        [node.node.degrade_seed(image)] +
        music_pair(p.value.reinterpret_as_int64()),
        children,
      )
    _ =>
      self.add(
        node.node.operation(image),
        node.node.value_words(image),
        children,
      )
  }
}

///|
/// An opaque query consumes its operands whole. Such operands may be deeper
/// than the projection limit, so use an iterative postorder, once per node.
fn MusicGraph::complete(
  self : MusicGraph,
  image : @layout.ScoreImage,
  root : WrittenNode,
) -> Int32 {
  let pending = [(root, false)]
  while pending.pop() is Some((node, ready)) {
    if self.whole.contains(node.node) {
      continue
    }
    if node.summary.shape is Empty {
      self.whole[node.node] = self.add(Silence, [], [])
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
      self.whole[node.node] = self.operation(
        image,
        node,
        children.map(c => self.whole[c.node]),
        every_instrument,
      )
    }
  }
  self.whole[root.node]
}

///|
/// Project only the left operand of a merge. The provider is shared by
/// every projected member and retains its own complete timing structure. A
/// step may set controls of instruments that only other members play: those
/// are left out, so that an edit there does not restart this member.
fn MusicGraph::project(
  self : MusicGraph,
  image : @layout.ScoreImage,
  leaf : WrittenNode,
  tone : Int32,
  path : Array[WrittenNode],
) -> Int32 {
  let mut id = match leaf.op {
    Chord(sound, notes, _, _) => self.tone(sound, notes[tone])
    _ => self.complete(image, leaf)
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
        [id, self.complete(image, provider)]
      _ => [id]
    }
    id = self.operation(image, node, children, playing)
  }
  id
}
