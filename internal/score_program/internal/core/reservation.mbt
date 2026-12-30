///|
/// The heap always contains V entries. Initially each is the cost of the
/// most expensive future voice. An existing voice or a carried onset can
/// displace the cheapest entry once, including when several share a route.
struct Reservation {
  heap : FixedArray[Int32]
  mut total : Int64
}

///|
pub fn reservation(voices : Int32) -> Reservation {
  { heap: FixedArray::make(voices, 0), total: 0L, }
}

///|
pub fn reserve_future(pool : Reservation, maximum : Int32) -> Unit {
  pool.total = pool.heap.length().to_int64() * maximum.to_int64()
  for i in 0..<pool.heap.length() {
    pool.heap[i] = maximum
  }
}

///|
fn Reservation::offer(self : Reservation, work : Int32) -> Unit {
  let a = self.heap
  if a.length() == 0 || work <= a[0] {
    return
  }
  self.total += work.to_int64() - a[0].to_int64()
  for i = 0 {
    let l = 2 * i + 1
    let r = l + 1
    if l >= a.length() {
      a[i] = work
      break
    }
    let child = if r < a.length() && a[r] < a[l] { r } else { l }
    if work <= a[child] {
      a[i] = work
      break
    }
    a[i] = a[child]
    continue child
  }
}

///|
pub fn reserve_follower(pool : Reservation, f : Follower) -> Unit {
  pool.offer(f.read_cost)
}

///|
pub fn reserved_reads(pool : Reservation) -> Int64 {
  pool.total
}
