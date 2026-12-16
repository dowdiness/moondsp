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
pub fn copy_image(dst : ArenaWords, slot : Int32, p : Program) -> Int32 {
  let words = p.image.writer_words()
  guard words.length() <= SLOT_WORDS else { abort("score exceeds slot") }
  put_words(dst, HEADER_WORDS + (slot - 1) * SLOT_WORDS, words)
  words.length()
}
