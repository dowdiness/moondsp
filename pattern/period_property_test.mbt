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
fn PeriodTree::doc(
  self : PeriodTree,
  serial : Ref[Int32],
) -> @pattern.PatternDoc[@pattern.ControlMap] raise {
  serial.val += 1
  let id = pid("period-node-\{serial.val}")
  match self {
    Leaf => origin_note("period-\{serial.val}", serial.val.to_int64(), 60.0)
    Fast(tree, num, den) => tree.doc(serial).fast(id~, factor=scale(num, den))
    Slow(tree, num, den) => tree.doc(serial).slow(id~, factor=scale(num, den))
    Rev(tree) => tree.doc(serial).rev(id~)
    Sequence(trees) =>
      @pattern.PatternDoc::sequence(
        id~,
        docs=trees.map(tree => tree.doc(serial)),
      )
    Stack(trees) =>
      @pattern.PatternDoc::stack(id~, docs=trees.map(tree => tree.doc(serial)))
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
fn PeriodTree::entries(self : PeriodTree) -> Array[PeriodTree] {
  match self {
    Stack(trees) =>
      trees.iter().flat_map(tree => tree.entries().iter()).collect()
    Fast(tree, num, den) => tree.entries().map(entry => Fast(entry, num, den))
    Slow(tree, num, den) => tree.entries().map(entry => Slow(entry, num, den))
    Rev(tree) => tree.entries().map(entry => Rev(entry))
    Leaf | Sequence(_) => [self]
  }
}

///|
test "a pattern's period is how long it takes to repeat, when Int64 holds it" {
  @qc.quick_check_fn(
    fn(ops : Array[Int32]) {
      let tree = period_tree(ops)
      tree.pat().entry_period().map(p => p.cycles()) ==
      tree.period().bind(p => p.rational())
    },
    max_success=1000,
  )
}

///|
test "a pattern loops exactly when every entry repeats within MAX_PERIOD" {
  let max = @time.Rational(@pattern.MAX_PERIOD, 1L)
  @qc.quick_check_fn_error(
    fn(ops : Array[Int32]) raise {
      let tree = period_tree(ops)
      let expected = tree
        .entries()
        .map(entry => entry.period().bind(p => p.rational()))
      let loops = expected.iter().all(p => p is Some(p) && p <= max)
      match tree.doc(Ref(0)).lower().looping() {
        Some(pattern) =>
          loops &&
          pattern.entries().map(entry => Some(entry.1.cycles())) == expected &&
          pattern
          .entries()
          .iter()
          .all(entry => entry.0.pat().entry_period() == Some(entry.1))
        None => !loops
      }
    },
    max_success=1000,
  )
}

///|
fn PeriodTree::queryable(
  self : PeriodTree,
  speed : Double,
  magnitude : Double,
) -> Bool {
  speed <= 4096.0 &&
  magnitude <= 4.0e18 &&
  (match self {
    Leaf => true
    Fast(tree, num, den) =>
      tree.queryable(
        speed * num.to_double() / den.to_double(),
        magnitude * num.to_double() * den.to_double(),
      )
    Slow(tree, num, den) =>
      tree.queryable(
        speed * den.to_double() / num.to_double(),
        magnitude * num.to_double() * den.to_double(),
      )
    Rev(tree) => tree.queryable(speed, magnitude)
    Sequence(trees) | Stack(trees) => {
      let count = trees.length().to_double()
      trees.iter().all(tree => tree.queryable(speed * count, magnitude * count))
    }
  })
}

///|
test "an onset's source start is its time within the pattern's period, or its own time without one" {
  let frame = @identity.SourceFrameId(@identity.SourceEpoch(1L), 50L)
  @qc.quick_check_fn_error(
    fn(ops : Array[Int32]) raise {
      let tree = period_tree(ops)
      guard tree.queryable(1.0, 1.0) else { return true }
      let span = tree
        .period()
        .bind(p => p.rational())
        .map(p => @bigint.BigInt::from_int64(p.num))
      tree
      .doc(Ref(0))
      .with_source_frame(frame~)
      .lower_tracked()
      .query(doc_span(0, 1, 2, 1))
      .iter()
      .all(event => {
        guard event.event().whole is Some(whole) else { return true }
        // Use an independent exact remainder, even for a negative start
        // and for a frame whose tick count exceeds Int64.
        let start = whole.begin
        event.source_start() ==
        (match span {
          Some(span) => {
            let n = @bigint.BigInt::from_int64(start.num)
            let period = @bigint.BigInt::from_int64(start.den) * span
            let offset = (n % period + period) % period
            offset.to_double() / start.den.to_double()
          }
          None => start.to_double()
        })
      })
    },
    max_success=1000,
  )
}

///|
test "a control signal repeats on whole cycles within MAX_PERIOD" {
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
    child
    .bind(p => bounded(p.lcm(BigRatio::one())))
    .bind(p => {
      let next = map(p)
      next.rational().bind(_ => bounded(next))
    })
  }
  let source = atom_id(900)
  @qc.quick_check_fn_error(
    fn(ops : Array[Int32]) raise {
      let codes = ops[:ops.length().min(6)].map(raw => raw & 0x7fffffff)
      let (num, den) = period_factors[codes.get(0).unwrap_or(0) %
        period_factors.length()]
      let mut doc = @pattern.PatternDoc::continuous(
        id=pid("signal"),
        key=Pan,
        f=_ => 0.0,
        signature="zero",
        period=Some(Period(@time.Rational(num, den))),
        source=Some(source),
      )
      let mut model = Some(
        big_ratio(
          @bigint.BigInt::from_int64(num),
          @bigint.BigInt::from_int64(den),
        ),
      )
      for index, code in codes[1:] {
        let (a, b) = period_factors[code / 3 % period_factors.length()]
        let (big_a, big_b) = (
          @bigint.BigInt::from_int64(a),
          @bigint.BigInt::from_int64(b),
        )
        let id = pid("signal-\{index}")
        match code % 3 {
          0 => {
            doc = doc.fast(id~, factor=scale(a, b))
            model = mapped(model, p => big_ratio(p.num * big_b, p.den * big_a))
          }
          1 => {
            doc = doc.slow(id~, factor=scale(a, b))
            model = mapped(model, p => big_ratio(p.num * big_a, p.den * big_b))
          }
          _ => {
            doc = doc.rev(id~)
            model = mapped(model, p => p.lcm(BigRatio::one()))
          }
        }
      }
      let traces = @pattern.PatternDoc::merge_control(
          id=pid("merged"),
          left=origin_note("signal-note", 901L, 60.0),
          right=doc,
        )
        .lower_tracked()
        .control_traces(source)
      let expected = model.bind(p => p.rational())
      !traces.is_empty() &&
      traces
      .iter()
      .all(trace => trace.period().map(p => p.cycles()) == expected)
    },
    max_success=1000,
  )
}
