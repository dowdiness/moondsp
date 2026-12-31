///|
/// An operation as it is written. `Node` reads it back. A rate, a delay and a period are
/// fractions, the numerator first.
pub(all) enum NodeRecord {
  Silence
  /// By `@palette.Sound::code`, and by the serial of the atom that it is written as.
  Note(sound~ : Int32, pitch~ : Double, atom~ : Int64)
  Chord(sound~ : Int32, pitches~ : Array[Int32], atom~ : Int64)
  Voice(sound~ : Int32)
  Number(Double)
  Trigger(slice~ : (Int32, Int32)?)
  Signal(
    shape~ : Int32,
    low~ : Double,
    high~ : Double,
    rate~ : (Int64, Int64),
    atom~ : Int64?,
  )
  /// The period is that after which its positions in the source come again, if they do.
  Frame(Node, frame~ : Int64, period~ : Int64?)
  Reference(Node, serials~ : (Int64, Int64, Int64))
  Stack(Array[Node])
  Sequence(Array[Node])
  Weighted(Array[Node], weights~ : Array[Int32])
  Turns(Array[Node], cycles~ : Array[Int32])
  Fast(Node, rate~ : (Int64, Int64))
  Shift(Node, cycles~ : (Int64, Int64))
  Rev(Node)
  Iter(Node, pieces~ : Int32)
  LoopCycle(Node, start~ : Int32, length~ : Int32)
  Scramble(Node, slots~ : Int32, seed~ : Int32, threshold~ : UInt64)
  Ply(Node, copies~ : Int32)
  Euclid(Node, steps~ : Array[Bool])
  Degrade(Node, seed~ : Int32, threshold~ : UInt64)
  /// The plain child, and then the changed one.
  Every(Node, Node, period~ : Int32)
  Jux(Node, Node)
  Instruments(Node, Node)
  Retrigger(Node, Node)
  Control(Node, setting~ : Setting, keys~ : ControlKeys)
}

///|
pub(all) enum Setting {
  Fixed(Double)
  /// `is_one_shot` if a value in it rises once with the age of a note.
  Provider(Node, is_one_shot~ : Bool)
}

///|
/// What a control sets, as `@control.Control::encode` writes it.
pub(all) enum ControlKeys {
  /// Nothing of a note. It is a value in the brackets of an effect.
  OfNoNote
  One(Int32)
  /// One for each instrument that it sets, with the slots in their order.
  ForInstruments(Array[(Int32, Int32)])
}

///|
fn push_long(words : Array[Int32], value : Int64) -> Unit {
  words.push(value.to_int())
  words.push((value >> 32).to_int())
}

///|
fn push_fraction(words : Array[Int32], value : (Int64, Int64)) -> Unit {
  push_long(words, value.0)
  push_long(words, value.1)
}

///|
fn push_double(words : Array[Int32], value : Double) -> Unit {
  push_long(words, value.reinterpret_as_int64())
}

///|
fn ControlKeys::push_to(self : ControlKeys, words : Array[Int32]) -> Unit {
  match self {
    OfNoNote => ()
    One(key) | ForInstruments([(_, key)]) => words.push(key)
    ForInstruments(keys) => {
      let set = keys.fold(init=0UL, (set, key) => set | (1UL << key.0))
      push_long(words, set.reinterpret_as_int64())
      for key in keys {
        words.push(key.1)
      }
    }
  }
}

///|
/// Where each of the `lengths` ends, if they follow one another.
fn push_ends(values : Array[Int32], lengths : Array[Int32]) -> Unit {
  let mut end = 0
  for length in lengths {
    end += length
    values.push(end)
  }
}

///|
/// Its number, how many children, value words and source words it has, and then these.
pub fn NodeRecord::to_words(self : NodeRecord) -> Array[Int32] {
  let values : Array[Int32] = []
  let source : Array[Int32] = []
  let (operation, children) : (Operation, Array[Node]) = match self {
    Silence => (Silence, [])
    Note(sound~, pitch~, atom~) => {
      values.push(sound)
      push_double(values, pitch)
      push_long(source, atom)
      (Note, [])
    }
    Chord(sound~, pitches~, atom~) => {
      values.push(sound)
      values.append(pitches)
      push_long(source, atom)
      (Chord, [])
    }
    Voice(sound~) => {
      values.push(sound)
      (Voice, [])
    }
    Number(value) => {
      push_double(values, value)
      (Number, [])
    }
    Trigger(slice~) => {
      if slice is Some((count, index)) {
        values.append([count, index])
      }
      (Trigger, [])
    }
    Signal(shape~, low~, high~, rate~, atom~) => {
      values.push(shape)
      push_double(values, low)
      push_double(values, high)
      push_fraction(values, rate)
      if atom is Some(atom) {
        push_long(source, atom)
      }
      (Signal, [])
    }
    Frame(child, frame~, period~) => {
      push_long(source, frame)
      if period is Some(period) {
        push_long(source, period)
      }
      (Frame, [child])
    }
    Reference(child, serials=(reference, binding, definition)) => {
      push_long(source, reference)
      push_long(source, binding)
      push_long(source, definition)
      (Reference, [child])
    }
    Stack(children) => (Stack, children)
    Sequence(children) => (Sequence, children)
    Weighted(children, weights~) => {
      push_ends(values, weights)
      (Weighted, children)
    }
    Turns(children, cycles~) => {
      push_ends(values, cycles)
      (Turns, children)
    }
    Fast(child, rate~) => {
      push_fraction(values, rate)
      (Fast, [child])
    }
    Shift(child, cycles~) => {
      push_fraction(values, cycles)
      (Shift, [child])
    }
    Rev(child) => (Rev, [child])
    Iter(child, pieces~) => {
      values.push(pieces)
      (Iter, [child])
    }
    LoopCycle(child, start~, length~) => {
      values.append([start, length])
      (LoopCycle, [child])
    }
    Scramble(child, slots~, seed~, threshold~) => {
      values.append([slots, seed])
      push_long(values, threshold.reinterpret_as_int64())
      (Scramble, [child])
    }
    Ply(child, copies~) => {
      values.push(copies)
      (Ply, [child])
    }
    Euclid(child, steps~) => {
      for plays in steps {
        values.push(if plays { 1 } else { 0 })
      }
      (Euclid, [child])
    }
    Degrade(child, seed~, threshold~) => {
      values.push(seed)
      push_long(values, threshold.reinterpret_as_int64())
      (Degrade, [child])
    }
    Every(plain, changed, period~) => {
      values.push(period)
      (Every, [plain, changed])
    }
    Jux(left, right) => (Jux, [left, right])
    Instruments(child, sounds) => (Instruments, [child, sounds])
    Retrigger(child, steps) => (Retrigger, [child, steps])
    Control(child, setting=Fixed(value), keys~) => {
      push_double(values, value)
      keys.push_to(values)
      (Control, [child])
    }
    Control(child, setting=Provider(provider, is_one_shot~), keys~) => {
      keys.push_to(values)
      source.push(provider_word(0, is_one_shot~))
      (Control, [child, provider])
    }
  }
  [
    operation.code(),
    children.length(),
    values.length(),
    source.length(),
    ..children.map(child => child.0),
    ..values,
    ..source,
  ]
}
