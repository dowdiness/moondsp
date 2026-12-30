///|
/// Numbers for another instance of this program, one after another. Whoever reads them
/// asks for the same things in the same order, so nothing says what they are.
priv struct Writer {
  words : Array[Int32]
}

///|
fn Writer::int(self : Writer, value : Int32) -> Unit {
  self.words.push(value)
}

///|
fn Writer::flag(self : Writer, value : Bool) -> Unit {
  self.int(if value { 1 } else { 0 })
}

///|
fn Writer::long(self : Writer, value : Int64) -> Unit {
  self.int(value.to_int())
  self.int((value >> 32).to_int())
}

///|
fn Writer::double(self : Writer, value : Double) -> Unit {
  self.long(value.reinterpret_as_int64())
}

///|
fn[T] Writer::list(
  self : Writer,
  all : ReadOnlyArray[T],
  put : (T) -> Unit,
) -> Unit {
  self.int(all.length())
  for each in all {
    put(each)
  }
}

///|
priv struct Reader {
  words : FixedArray[Int32]
  mut at : Int32
}

///|
fn Reader::int(self : Reader) -> Int32 {
  self.at += 1
  self.words[self.at - 1]
}

///|
fn Reader::flag(self : Reader) -> Bool {
  self.int() != 0
}

///|
fn Reader::long(self : Reader) -> Int64 {
  let low = self.int().to_int64() & 0xffffffffL
  (self.int().to_int64() << 32) | low
}

///|
fn Reader::double(self : Reader) -> Double {
  self.long().reinterpret_as_double()
}

///|
fn[T] Reader::list(self : Reader, get : () -> T) -> ReadOnlyArray[T] {
  let count = self.int()
  ReadOnlyArray::from_array([ for _ in 0..<count => get() ])
}

///|
/// A place or a number, which is not below 0, or -1 for none.
fn Writer::index(self : Writer, index : Int32?) -> Unit {
  self.int(index.unwrap_or(-1))
}

///|
fn Reader::index(self : Reader) -> Int32? {
  match self.int() {
    -1 => None
    index => Some(index)
  }
}

///|
fn Writer::effect(self : Writer, effect : WrittenEffect) -> Unit {
  let {
    id: { call, nth, },
    effect,
    values,
    readers,
    marks,
    has_lowpass,
    has_highpass,
    hears_room,
    hears_delay,
    at,
    plays_into,
    section,
  } = effect
  self.long(call.epoch.serial)
  self.long(call.serial)
  self.int(nth)
  self.int(effect)
  self.list(values, value => {
    let { at, least, most, may_rest, } = value
    self.int(at)
    self.double(least)
    self.double(most)
    self.flag(may_rest)
  })
  self.list(readers, reader => self.index(reader))
  self.list(marks, mark => self.int(mark))
  self.flag(has_lowpass)
  self.flag(has_highpass)
  self.flag(hears_room)
  self.flag(hears_delay)
  self.int(at)
  self.index(plays_into)
  self.int(section)
}

///|
/// The fields of a record are read in the order in which they stand here.
fn Reader::effect(self : Reader) -> WrittenEffect {
  let epoch = @identity.SourceEpoch(self.long()) catch {
    _ => abort("not an epoch")
  }
  let call = @identity.SourceAtomId(epoch, self.long()) catch {
    _ => abort("not a call")
  }
  let id : @identity.EffectId = { call, nth: self.int(), }
  let effect = self.int()
  let values = self.list(() => {
    let at = self.int()
    let least = self.double()
    let most = self.double()
    @palette.EffectValue::{ at, least, most, may_rest: self.flag(), }
  })
  let readers = self.list(() => self.index())
  let marks = self.list(() => self.int())
  let has_lowpass = self.flag()
  let has_highpass = self.flag()
  let hears_room = self.flag()
  let hears_delay = self.flag()
  let at = self.int()
  let plays_into = self.index()
  let section = self.int()
  {
    id,
    effect,
    values,
    readers,
    marks,
    has_lowpass,
    has_highpass,
    hears_room,
    hears_delay,
    at,
    plays_into,
    section,
  }
}

///|
/// A compiled score as numbers, for `Output::from_words` of another instance. The catalog is
/// left out: the other one has it from the text of the sounds. `samples` are the slots of
/// the waveforms that the score needs.
pub fn Output::words(
  self : Output,
  samples~ : ReadOnlyArray[Int32],
) -> FixedArray[Int32] {
  let { program, effects: { written, sections, }, .. } = self
  let writer = Writer::{ words: [], }
  writer.list(samples, slot => writer.int(slot))
  writer.list(sections, section => writer.int(section))
  writer.list(written, effect => writer.effect(effect))
  writer.int(@build.playable_words(program))
  let image = @build.words(program)
  writer.int(image.length())
  let from = writer.words.length()
  FixedArray::makei(from + image.length(), i => {
    if i < from {
      writer.words[i]
    } else {
      image[i - from]
    }
  })
}

///|
/// The score that `Output::words` wrote with the same catalog, and the slots of its samples.
pub fn Output::from_words(
  words : FixedArray[Int32],
  catalog : @palette.Catalog,
) -> (Output, ReadOnlyArray[Int32]) {
  let reader = Reader::{ words, at: 0, }
  let samples = reader.list(() => reader.int())
  let sections = reader.list(() => reader.int())
  let written = reader.list(() => reader.effect())
  let prefix = reader.int()
  let image = FixedArray::make(reader.int(), 0)
  words.blit_to(image, src_offset=reader.at, len=image.length())
  let effects : WrittenEffects = { written, sections, }
  ({ program: @build.seal(image, prefix), catalog, effects, }, samples)
}
