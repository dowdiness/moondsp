///|
#cfg(target="native")
pub type Region = FixedArray[Int32]

///|
#cfg(not(target="native"))
pub type Region = (Int32) -> Int32

///|
#cfg(target="native")
fn region_get(words : Region, index : Int32) -> Int32 {
  words[index]
}

///|
#cfg(not(target="native"))
fn region_get(read : Region, index : Int32) -> Int32 {
  read(index)
}

///|
priv enum Image {
  Local(FixedArray[Int32])
  Shared(Int32, Region)
}

///|
#alias("_[_]")
fn Image::get(self : Image, index : Int32) -> Int32 {
  match self {
    Local(words) => words[index]
    Shared(offset, read) => region_get(read, offset + index)
  }
}

///|
fn Image::writer_words(self : Image) -> FixedArray[Int32] {
  guard self is Local(words) else { abort("comparison belongs to the writer") }
  words
}

///|
fn descriptor(image : Image) -> Program {
  { image, size: 0, prefix: 0, count: 0, table: 0, looped: false, ticks: 0L, }
}

///|
pub fn seal(words : FixedArray[Int32], prefix : Int32) -> Program {
  if words[HEADER_KIND] == KIND_REPEATING_SONG {
    let table = words[HEADER_TABLE]
    words[HEADER_REPEAT_CEILING] = repeat_ceiling(
      score_i64(words, table),
      score_i64(words, table + 2),
      score_i64(words, prefix + 2),
      score_i64(words, prefix + 4),
    )
  }
  let p = descriptor(Local(words))
  bind_slot(p, words.length(), prefix)
  p
}

///|
fn slot(offset : Int32, read : Region) -> Program {
  descriptor(Shared(offset, read))
}

///|
fn bind_slot(p : Program, size : Int32, prefix : Int32) -> Unit {
  let w = p.image
  p.size = size
  p.prefix = prefix
  p.table = w[HEADER_TABLE]
  p.looped = w[HEADER_KIND] == KIND_LOOP
  p.count = if p.looped { 1 } else { w[p.table + TABLE_OCCURRENCE_COUNT] }
  p.ticks = image_score_i64(w, prefix)
}

///|
pub fn score_i64(w : FixedArray[Int32], pos : Int32) -> Int64 {
  (w[pos + 1].to_int64() << 32) | (w[pos].to_int64() & 0xffffffffL)
}

///|
pub fn branch_route(
  w : FixedArray[Int32],
  route : Int32,
  index : Int32,
) -> Int32 {
  image_branch_route(Local(w), route, index)
}

///|
pub fn member_choices(w : FixedArray[Int32], row : Int32) -> Int32 {
  image_member_choices(Local(w), row)
}

///|
pub fn route_root(w : FixedArray[Int32], root : Int32) -> Int32 {
  image_route_root(Local(w), root)
}

///|
pub fn read_mixed(
  bus : BusReader,
  w : FixedArray[Int32],
  route : Int32,
  key : @control.Control,
  c : Int64,
  num : Int64,
  den : Int64,
  entry : Int64,
  ticks : Int64,
) -> @control.ControlValue {
  let code = key.encode()
  let schema = if key.is_instrument_param() {
    param_schema([key])
  } else {
    empty_schema
  }
  let slot = schema_slot_of_encoded(schema, code)
  let values = FixedArray::make(slot + 1, @control.ControlValue::absent())
  walk_route(
    bus,
    Local(w),
    -route,
    WalkFollow,
    c,
    num,
    den,
    entry,
    ticks,
    @control.Control::encoded_instrument(code),
    schema,
    1UL << slot,
    0UL,
    values,
  )
  values[slot]
}
