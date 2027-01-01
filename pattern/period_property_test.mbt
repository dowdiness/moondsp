///|
priv enum PeriodTree {
  Leaf
  Fast(PeriodTree, Int64, Int64)
  Slow(PeriodTree, Int64, Int64)
  Rev(PeriodTree)
  Sequence(Array[PeriodTree])
  Stack(Array[PeriodTree])
}

///|
let period_factors : Array[(Int64, Int64)] = [
  (2, 1),
  (3, 2),
  (5, 1),
  (7, 3),
  (32, 1),
  (33, 1),
  (1024, 1),
  (1025, 1),
  (1, 1024),
  (1000003, 1),
  (999999937, 7),
  (2147483647, 1),
  (1, 2147483647),
  (4611686018427387903, 1),
  (1, 9223372036854775783),
]

///|
fn period_tree(ops : Array[Int32]) -> PeriodTree {
  let trees : Array[PeriodTree] = []
  for raw in ops[:ops.length().min(16)] {
    let raw = raw & 0x7fffffff
    let op = raw % 8
    let (num, den) = period_factors[raw / 8 % period_factors.length()]
    match (op, trees.pop()) {
      (0 | 1, top) => {
        if top is Some(tree) {
          trees.push(tree)
        }
        trees.push(if op == 0 { Leaf } else { Fast(Leaf, num, den) })
      }
      (2, Some(tree)) => trees.push(Fast(tree, num, den))
      (3 | 4, Some(tree)) => trees.push(Slow(tree, num, den))
      (5, Some(tree)) => trees.push(Rev(tree))
      (6, Some(tree)) =>
        match trees.pop() {
          Some(other) => trees.push(Sequence([other, tree]))
          None => trees.push(Sequence([tree]))
        }
      (7, Some(tree)) =>
        match trees.pop() {
          Some(other) => trees.push(Stack([other, tree]))
          None => trees.push(tree)
        }
      (_, None) => trees.push(Leaf)
      (_, Some(tree)) => trees.push(tree)
    }
  }
  match trees {
    [] => Leaf
    [tree] => tree
    _ => Stack(trees)
  }
}

///|
fn PeriodTree::pat(self : PeriodTree) -> @pattern.Pat[Int32] {
  match self {
    Leaf => @pattern.Pat::pure(1)
    Fast(tree, num, den) => tree.pat().fast(scale(num, den))
    Slow(tree, num, den) => tree.pat().slow(scale(num, den))
    Rev(tree) => tree.pat().rev()
    Sequence(trees) => @pattern.sequence(trees.map(tree => tree.pat()))
    Stack(trees) => @pattern.stack(trees.map(tree => tree.pat()))
  }
}

///|
priv struct BigRatio {
  num : @bigint.BigInt
  den : @bigint.BigInt
}

///|
fn big_gcd(a : @bigint.BigInt, b : @bigint.BigInt) -> @bigint.BigInt {
  let zero = @bigint.BigInt::from_int(0)
  let mut x = a
  let mut y = b
  while y != zero {
    let t = y
    y = x % y
    x = t
  }
  x
}

///|
fn big_ratio(num : @bigint.BigInt, den : @bigint.BigInt) -> BigRatio {
  let g = big_gcd(num, den)
  { num: num / g, den: den / g, }
}

///|
fn BigRatio::rational(self : BigRatio) -> @time.Rational? {
  let max = @bigint.BigInt::from_int64(9223372036854775807L)
  guard self.num <= max && self.den <= max else { return None }
  Some(@time.Rational(self.num.to_int64(), self.den.to_int64()))
}

///|
fn BigRatio::lcm(self : BigRatio, other : BigRatio) -> BigRatio {
  let num = self.num / big_gcd(self.num, other.num) * other.num
  big_ratio(num, big_gcd(self.den, other.den))
}

///|
fn BigRatio::one() -> BigRatio {
  big_ratio(@bigint.BigInt::from_int(1), @bigint.BigInt::from_int(1))
}

///|
fn PeriodTree::period(self : PeriodTree) -> BigRatio? {
  fn fits(ratio : BigRatio) -> BigRatio? {
    ratio.rational().map(_ => ratio)
  }
  fn big(value : Int64) -> @bigint.BigInt {
    @bigint.BigInt::from_int64(value)
  }
  fn common(periods : Array[BigRatio?]) -> BigRatio? {
    let mut result : BigRatio? = None
    for period in periods {
      guard period is Some(p) else { return None }
      result = match result {
        None => Some(p)
        Some(r) => fits(r.lcm(p))
      }
      guard result is Some(_) else { return None }
    }
    result
  }
  match self {
    Leaf => Some(BigRatio::one())
    Fast(tree, num, den) =>
      tree
      .period()
      .bind(p => fits(big_ratio(p.num * big(den), p.den * big(num))))
    Slow(tree, num, den) =>
      tree
      .period()
      .bind(p => fits(big_ratio(p.num * big(num), p.den * big(den))))
    Rev(tree) => tree.period().bind(p => fits(p.lcm(BigRatio::one())))
    Sequence(trees) =>
      common(trees.map(tree => tree.period())).bind(p => {
        fits(p.lcm(BigRatio::one()))
      })
    Stack(trees) => common(trees.map(tree => tree.period()))
  }
}

///|
test "a pattern's period is how long it takes to repeat, when Int64 holds it" {
  @qc.quick_check_fn(
    fn(ops : Array[Int32]) {
      let tree = period_tree(ops)
      tree.pat().period().map(p => p.cycles) ==
      tree.period().bind(p => p.rational())
    },
    max_success=1000,
  )
}

///|
test "a control signal's period follows its time transforms within MAX_PERIOD" {
  let max = BigRatio::one().lcm(
    big_ratio(
      @bigint.BigInt::from_int64(@pattern.MAX_PERIOD),
      @bigint.BigInt::from_int(1),
    ),
  )
  fn bounded(period : BigRatio) -> BigRatio? {
    guard period.rational() is Some(_) else { return None }
    let over = period.num > max.num * period.den
    if over {
      None
    } else {
      Some(period)
    }
  }
  fn mapped(child : BigRatio?, map : (BigRatio) -> BigRatio) -> BigRatio? {
    child.bind(p => {
      let next = map(p)
      next.rational().map(_ => next)
    })
  }
  let source = @identity.SourceAtomId::SourceAtomId(
    @identity.SourceEpoch::SourceEpoch(1L),
    900L,
  )
  @qc.quick_check_fn_error(
    fn(ops : Array[Int32]) raise {
      let codes = ops[:ops.length().min(6)].map(raw => raw & 0x7fffffff)
      let (num, den) = period_factors[codes.get(0).unwrap_or(0) %
        period_factors.length()]
      let mut sig = @pattern.ControlSignal::continuous(
        _ => 0.0,
        period=@pattern.Period(@time.Rational(num, den)),
      )
      let mut model = Some(
        big_ratio(
          @bigint.BigInt::from_int64(num),
          @bigint.BigInt::from_int64(den),
        ),
      )
      for code in codes[1:] {
        let (a, b) = period_factors[code / 3 % period_factors.length()]
        let (big_a, big_b) = (
          @bigint.BigInt::from_int64(a),
          @bigint.BigInt::from_int64(b),
        )
        match code % 3 {
          0 => {
            sig = sig.through(@pattern.TimeMap::scaled(scale(a, b)))
            model = mapped(model, p => big_ratio(p.num * big_b, p.den * big_a))
          }
          1 => {
            sig = sig.through(@pattern.TimeMap::scaled(scale(b, a)))
            model = mapped(model, p => big_ratio(p.num * big_a, p.den * big_b))
          }
          _ => {
            sig = sig.through(@pattern.TimeMap::mirrored())
            model = mapped(model, p => p.lcm(BigRatio::one()))
          }
        }
      }
      let bus = @pattern.ControlBus(key=Pan, signal=sig, source~)
      let traces = @pattern.ControlBus::traces_for([bus], source)
      let expected = model.bind(bounded).bind(p => p.rational())
      !traces.is_empty() &&
      traces.iter().all(trace => trace.period().map(p => p.cycles) == expected)
    },
    max_success=1000,
  )
}
