///|
/// SplitMix64 step. Keep the entire signed onset, including bits a Double loses.
fn mix(state : UInt64, word : Int64) -> UInt64 {
  let x = (state ^ word.reinterpret_as_uint64()) + 0x9e3779b97f4a7c15UL
  let x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9UL
  let x = (x ^ (x >> 27)) * 0x94d049bb133111ebUL
  x ^ (x >> 31)
}

///|
pub fn draw(seed : Int32, num : Int64, den : Int64) -> UInt64 {
  mix(mix(mix(0UL, seed.to_int64()), num), den) >> 11
}
