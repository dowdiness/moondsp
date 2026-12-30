///|
test "reservation equals exhaustive carry dispatch, including ties and dirty heaps" {
  let pools = Array::makei(5, n => reservation(n))
  @qc.quick_check_fn_error(
    fn(data : (Byte, Byte, UInt32, UInt32)) raise {
      let n = data.0.to_int() % 5
      let future = data.1.to_int() % 8
      let active = Array::makei(n, i => {
        ((data.2 >> (i * 3)) & 7U).reinterpret_as_int()
      })
      let carry = Array::makei((data.3 >> 30).reinterpret_as_int(), i => {
        ((data.3 >> (i * 3)) & 7U).reinterpret_as_int()
      })
      fn dispatch(row : Int32) -> Int32 {
        if row == carry.length() {
          return active.fold(init=0, (sum, cost) => sum + cost.max(future))
        }
        let mut best = dispatch(row + 1)
        for i in 0..<n {
          let old = active[i]
          active[i] = carry[row]
          best = best.max(dispatch(row + 1))
          active[i] = old
        }
        best
      }
      let pool = pools[n]
      reserve_future(pool, future)
      for cost in active {
        pool.offer(cost)
      }
      for cost in carry {
        pool.offer(cost)
      }
      assert_eq(reserved_reads(pool), dispatch(0).to_int64())
      true
    },
    max_success=2000,
  )
}
