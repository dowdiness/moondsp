///|
/// Compare lengths before payloads. Equal-length comparisons scan at most
/// the shorter address. Offsets only locate the keys in their own slots.
pub fn compare_member_keys(
  a : FixedArray[Int32],
  x : Int32,
  b : FixedArray[Int32],
  y : Int32,
) -> Int32 {
  let left = a[x]
  let right = b[y]
  for i in 0..<=a[left] {
    let order = a[left + i].compare(b[right + i])
    if order != 0 {
      return order
    }
  }
  a[x + 1].compare(b[y + 1])
}
