///|
/// A limit that a score spends some of, before it is refused.
#non_exhaustive
#derive(Eq, Hash, Debug)
pub(all) enum PlaybackBudget {
  /// Events emitted in a single audio-block query.
  EventsPerBlock
  /// Composite query work estimate (calls, returned events, and merge steps).
  QueryWork
  /// Recursive query evaluations in a single compiled audio-block query.
  QueryCalls
  /// Intermediate rows emitted in a single audio-block query.
  EmittedRows
  /// Total control-bus reads per block (onset queries plus active voice followers).
  BlockReads
  /// Post-query passes in a single audio-block query.
  QueryPasses
  /// Nested query call depth.
  QueryDepth
  /// Exact rational time denominator/numerator growth.
  TimePrecision
  /// UTF-16 code units of the source.
  TextLength
  /// Occurrences and gaps of a song.
  SongParts
  /// Visits when lowering and measuring the score.
  Construction
  /// Members and words of the compiled score.
  CompiledSize
}

///|
/// What in the score spends some of a budget.
#derive(Eq, Compare, Hash, Debug)
pub(all) enum BudgetSource {
  /// Whole song section contribution (when no single layer is attributed).
  Section(name~ : String)
  /// Named `let` binding layer, optionally inside a song section. The line is
  /// that of the `let`.
  Layer(section~ : String?, name~ : String, line~ : Int32?)
  /// A branch of a stack, named by the start of its code.
  Branch(section~ : String?, position~ : TextPosition, name~ : String)
  /// A branch of a stack whose text is not known, counted from 1.
  StackBranch(section~ : String?, index~ : Int32)
  /// Continuous-control follower reads reserved for a voice pool.
  PoolFollowers(pool~ : String)
  /// What an effect of the text reads after a pattern.
  SoundAfter(name~ : String)
}

///|
/// Measured usage against a playback budget, or `Overflow` when the figure
/// exceeded what the measurement can represent. A capped figure is never
/// reported as `Measured`.
#derive(Eq, Debug)
pub(all) enum BudgetUsage {
  Measured(Double)
  Overflow
}

///|
pub impl Compare for BudgetUsage with fn compare(self, other) {
  match (self, other) {
    (Overflow, Overflow) => 0
    (Overflow, Measured(_)) => 1
    (Measured(_), Overflow) => -1
    (Measured(a), Measured(b)) => a.compare(b)
  }
}

///|
fn BudgetUsage::from_double(value : Double) -> BudgetUsage {
  if value.is_nan() || value.is_inf() {
    Overflow
  } else {
    Measured(value)
  }
}

///|
pub impl Add for BudgetUsage with fn add(self, other) {
  match (self, other) {
    (Overflow, _) | (_, Overflow) => Overflow
    (Measured(a), Measured(b)) => BudgetUsage::from_double(a + b)
  }
}

///|
/// How much of a budget one source spends.
#derive(Eq, Debug)
pub struct BudgetShare {
  source : BudgetSource
  usage : BudgetUsage
}

///|
pub fn BudgetShare::BudgetShare(
  source~ : BudgetSource,
  usage~ : BudgetUsage,
) -> BudgetShare {
  { source, usage, }
}

///|
/// What a score spends of one budget at its most demanding, whether that
/// refuses it or not.
#derive(Eq, Debug)
pub struct BudgetUse {
  budget : PlaybackBudget
  usage : BudgetUsage
  /// Maximum allowed value for `budget`.
  limit : Double
  /// Peak cycle window in an arrangement, when applicable.
  window : @time.Span?
  /// Top contributors sorted by usage descending (empty when unattributed).
  heaviest : ReadOnlyArray[BudgetShare]
  /// How the heaviest way through the score adds up to the usage, from a
  /// literal. Empty for a budget that the calls of the text do not multiply.
  steps : ReadOnlyArray[CostStep]
}

///|
pub fn BudgetUse::BudgetUse(
  budget~ : PlaybackBudget,
  usage~ : BudgetUsage,
  limit~ : Double,
  window? : @time.Span,
  heaviest~ : ReadOnlyArray[BudgetShare] = [],
) -> BudgetUse {
  { budget, usage, limit, window, heaviest, steps: [], }
}

///|
/// What a score spends of one budget, as the check that could refuse it found.
/// Naming what spends it means measuring again, so that waits to be asked for.
pub struct Spending {
  budget : PlaybackBudget
  priv usage : BudgetUsage
  priv limit : Double
  priv blame : Blamer
}

///|
/// The heaviest sources, the way through the heaviest, and the window where they add up.
priv struct Blame {
  heaviest : ReadOnlyArray[BudgetShare]
  steps : Array[CostStep]
  window : @time.Span?
}

///|
type Blamer = (PlaybackBudget, BudgetUsage) -> Blame

///|
fn blame_nothing(_budget : PlaybackBudget, _usage : BudgetUsage) -> Blame {
  { heaviest: [], steps: [], window: None, }
}

///|
fn Spending::of(
  budget : PlaybackBudget,
  used : Double,
  limit : Double,
  blame : Blamer,
) -> Spending {
  { budget, usage: BudgetUsage::from_double(used), limit, blame, }
}

///|
fn Spending::counted(
  budget : PlaybackBudget,
  used : Int32,
  limit : Int32,
) -> Spending {
  Spending::of(budget, used.to_double(), limit.to_double(), blame_nothing)
}

///|
fn Spending::is_over(self : Spending) -> Bool {
  match self.usage {
    Measured(used) => used > self.limit
    Overflow => true
  }
}

///|
fn BudgetUsage::ratio(self : BudgetUsage, limit : Double) -> Double {
  match self {
    Measured(used) if limit > 0.0 => used / limit
    _ => 1.0 / 0.0
  }
}

///|
/// How much of the budget is used, 1 at the limit.
pub fn Spending::ratio(self : Spending) -> Double {
  self.usage.ratio(self.limit)
}

///|
/// The spending nearest its limit, or furthest past it. The first of equals.
fn Spending::nearer(self : Spending?, other : Spending) -> Spending? {
  match self {
    Some(best) if !(other.ratio() > best.ratio()) => self
    _ => Some(other)
  }
}

///|
/// Name what spends the most.
pub fn Spending::explain(self : Spending) -> BudgetUse {
  let { budget, usage, limit, blame, } = self
  let { heaviest, steps, window, } = blame(budget, usage)
  // A share counts its source alone, which can be less exact than the whole.
  let heaviest = heaviest.map(share => {
    ..share,
    usage: if share.usage < usage {
      share.usage
    } else {
      usage
    },
  })
  let steps = ReadOnlyArray::from_array(telling_steps(steps, usage))
  { budget, usage, limit, window, heaviest, steps, }
}

///|
/// Refuse a score that is over one of the limits, naming the one furthest past.
fn refuse_over(spendings : Array[Spending]) -> Unit raise SourceProblem {
  let worst = for next in spendings; worst = None {
    continue if next.is_over() { Spending::nearer(worst, next) } else { worst }
  } nobreak {
    worst
  }
  if worst is Some(over) {
    raise OverLimit(Budget(over.explain()))
  }
}

///|
/// The most that is spent of each budget, nearest its limit first.
pub fn nearest_limits(spendings : Array[Spending]) -> Array[Spending] {
  let nearest : Map[PlaybackBudget, Spending] = Map([])
  for next in spendings {
    nearest.update(next.budget, best => Spending::nearer(best, next))
  }
  let spendings = [ for _, spending in nearest => spending ]
  spendings.sort_by((a, b) => b.ratio().compare(a.ratio()))
  spendings
}
