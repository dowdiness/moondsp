///|
#cfg(target="js")
#external
type ArenaWords

///|
#cfg(not(target="js"))
pub type ArenaWords = FixedArray[Int32]

///|
#cfg(target="js")
pub extern "js" fn arena_words(size : Int32) -> ArenaWords =
  #| size => new Int32Array(size)

///|
#cfg(target="js")
pub extern "js" fn view_words(memory : ArenaWords) -> FixedArray[Int32] =
  #| a => a

///|
#cfg(not(target="js"))
pub fn arena_words(size : Int32) -> ArenaWords {
  FixedArray::make(size, 0)
}

///|
#cfg(not(target="js"))
pub fn view_words(memory : ArenaWords) -> FixedArray[Int32] {
  memory
}

///|
#cfg(target="js")
extern "js" fn put_rows(
  dst : ArenaWords,
  at : Int32,
  rows : FixedArray[UInt16],
) -> Unit =
  #| (dst,at,rows) => Int32Array.prototype.set.call(dst,rows,at)

///|
#cfg(not(target="js"))
fn put_rows(dst : ArenaWords, at : Int32, rows : FixedArray[UInt16]) -> Unit {
  for i, row in rows {
    dst[at + i] = row.to_int()
  }
}

///|
#cfg(target="js")
extern "js" fn put_words(
  dst : ArenaWords,
  at : Int32,
  words : FixedArray[Int32],
) -> Unit =
  #| (dst,at,words) => Int32Array.prototype.set.call(dst,words,at)

///|
#cfg(not(target="js"))
fn put_words(
  dst : FixedArray[Int32],
  at : Int32,
  words : FixedArray[Int32],
) -> Unit {
  words.blit_to(dst, dst_offset=at, len=words.length())
}

///|
/// Write the program and its comparison as one unit on the authoring side.
/// The host owns the grant, request metadata and final atomic publication.
pub fn write_score(
  target : ArenaWords,
  slot : Int32,
  program : Program,
  base? : Program,
) -> Unit {
  guard slot >= 1 && slot <= SLOTS else { abort("invalid score slot") }
  let words = view_words(target)
  words[SIZE] = copy_image(target, slot, program)
  words[PREFIX] = executable_words(program)
  words[COUNT] = match base {
    Some(old) => copy_comparison(target, compare_scores(old, program))
    None => 0
  }
}

///|
fn copy_image(dst : ArenaWords, slot : Int32, p : Program) -> Int32 {
  let words = p.image.writer_words()
  guard words.length() <= SLOT_WORDS else { abort("score exceeds slot") }
  put_words(dst, HEADER_WORDS + (slot - 1) * SLOT_WORDS, words)
  words.length()
}
