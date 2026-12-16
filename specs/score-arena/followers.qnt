module followers {
  // Equal-cost images have distinct identities. Static rows need no image.
  pure def cost(i: int): int = if (i == 1) 0 else if (i == 2) 1 else 3
  type Modulation = Static | Following(int)
  type Voice = Idle | Active(Modulation) | Releasing(Modulation)
  type Carry = Empty | Pending(Modulation)
  type Batch = None | Rows({ first: Modulation, second: Carry })
  type Transport = Playing | Paused | Ended
  type Playback = { score: int, a: Voice, b: Voice, batch: Batch, mode: Transport }
  pure def onset(i: int): Modulation = if (cost(i) == 0) Static else Following(i)
  pure def source(m: Modulation): int = match m {
    | Static => 0
    | Following(i) => i
  }
  pure def owner(v: Voice): int = match v {
    | Idle => 0
    | Active(m) => source(m)
    | Releasing(m) => source(m)
  }
  pure def queued(c: Carry): int = match c {
    | Empty => 0
    | Pending(m) => source(m)
  }
  pure def firstRow(p: Playback): int = match p.batch {
    | None => 0
    | Rows(r) => source(r.first)
  }
  pure def secondRow(p: Playback): int = match p.batch {
    | None => 0
    | Rows(r) => queued(r.second)
  }
  pure def live(p: Playback): Set[int] =
    Set(p.score, owner(p.a), owner(p.b), firstRow(p), secondRow(p)).exclude(Set(0))
  pure def reads(i: int): int = if (i == 0) 0 else cost(i)
  pure def work(p: Playback): int = reads(owner(p.a)) + reads(owner(p.b))
  pure def max2(x: int, y: int): int = if (x > y) x else y

  // Top two: both voices, both rows, or the largest from each pair.
  pure def budget(p: Playback): int = {
    // Ended can drain old rows but cannot mix them with fresh playback.
    val m = if (p.mode == Ended) 0 else cost(p.score)
    val a = max2(0, reads(owner(p.a)) - m)
    val b = max2(0, reads(owner(p.b)) - m)
    val c = max2(0, reads(firstRow(p)) - m)
    val d = max2(0, reads(secondRow(p)) - m)
    val excess = max2(max2(a + b, c + d), max2(a, b) + max2(c, d))
    if (p.mode == Ended) max2(excess, 2 * cost(p.score)) else 2 * m + excess
  }

  // Independent oracle: leave each voice alone or replace it with future
  // material, after optionally dispatching each row into either voice.
  pure def future(p: Playback): int = {
    val m = cost(p.score)
    val a = reads(owner(p.a))
    val b = reads(owner(p.b))
    if (p.mode == Ended) max2(work(p), m + m)
    else max2(work(p), max2(m + a, max2(m + b, m + m)))
  }
  pure def lastRow(p: Playback, row: Carry): int = match row {
    | Empty => future(p)
    | Pending(m) => max2(future(p), max2(
        future({ ...p, a: Active(m) }), future({ ...p, b: Active(m) })))
  }

  pure def oracle(p: Playback): int = match p.batch {
    | None => future(p)
    | Rows(r) => max2(lastRow(p, r.second), max2(
        lastRow({ ...p, a: Active(r.first) }, r.second),
        lastRow({ ...p, b: Active(r.first) }, r.second)))
  }

  type State = { play: Playback, grant: int, reserved: int, broken: bool, n: int }
  var s: State
  val slots = 1.to(s.n)
  pure def fresh(i: int): Playback = { score: i, a: Idle, b: Idle, batch: None, mode: Playing }
  pure def initial(n: int, i: int, g: int): State =
    { play: fresh(i), grant: g, reserved: 2 * cost(i), broken: false, n: n }
  action init = {
    nondet i = 1.to(5).oneOf()
    nondet g = 1.to(5).exclude(Set(i)).oneOf()
    s' = initial(5, i, g)
  }
  action shortArena = s' = initial(4, 2, 3)

  action audio(p: Playback, preserved: bool): bool = all {
    s.play.mode != Paused,
    s' = { ...s, play: p, broken: s.broken or not(preserved) or p.score != s.play.score
           or not(live(p).subseteq(live(s.play))) }
  }
  pure def dispatch(p: Playback, m: Modulation, toA: bool): Playback =
    if (toA) { ...p, a: Active(m) } else { ...p, b: Active(m) }

  // No adoption between the two deliveries, even at the last sample.
  action drain(fault: str): bool = all { s.play.mode != Paused, {
    val p = s.play
    nondet x = Set(false, true).oneOf()
    nondet y = Set(false, true).oneOf()
    nondet mode = (if (p.mode == Ended) Set(Ended) else Set(Playing, Ended)).oneOf()
    match p.batch {
      | None => audio({ ...p, mode: mode }, true)
      | Rows(r) => {
        val one = dispatch(p, if (fault == "retarget") onset(p.score) else r.first, x)
        val both = match r.second {
          | Empty => one
          | Pending(m) => if (fault == "dropLast" and mode == Ended) one else dispatch(one, m, y)
        }
        val post = { ...both, mode: mode, batch: if (fault == "replay") p.batch else None }
        audio(post, (if (x) one.a else one.b) == Active(r.first) and post.batch == None and
          match r.second {
            | Empty => both == one
            | Pending(m) => (if (y) both.a else both.b) == Active(m)
          })
      }
    }
  } }
  action render(fault: str): bool = {
    val p = s.play
    nondet first = Set(true, false).oneOf()
    val v = if (first) p.a else p.b
    def bindVoice(x: Voice): Playback = if (first) { ...p, a: x } else { ...p, b: x }
    any {
      // A direct start or a steal replaces the entire prior binding.
      all { p.mode == Playing, p.batch == None, {
        val started = if (fault == "staleSteal" and owner(v) != 0) Active(Following(owner(v)))
                      else Active(onset(p.score))
        audio(bindVoice(started), owner(started) == source(onset(p.score)))
      } },
      all { p.mode == Playing, p.batch == None, {
        val m = onset(p.score)
        nondet lead = Set(Static, m).oneOf()
        nondet row = Set(Empty, Pending(m), Pending(Static)).oneOf()
        nondet mode = Set(Playing, Ended).oneOf()
        audio({ ...p, mode: mode, batch: Rows({ first: lead, second: row }) }, true)
      } },
      all { fault == "mixed", firstRow(p) != 0, firstRow(p) != p.score, cost(p.score) > 0,
        audio({ ...p, batch: Rows({ first: Following(firstRow(p)), second: Pending(onset(p.score)) }) }, true) },
      all { p.mode == Ended, audio(fresh(p.score), true) },
      all { v != Idle, {
        val after = match v {
          | Active(m) => Releasing(if (fault == "dropRelease") Static else m)
          | _ => Idle
        }
        audio(bindVoice(after), match v {
          | Active(_) => owner(after) == owner(v)
          | _ => after == Idle
        })
      } }
    }
  }

  // Collapse publication through acknowledgement into one transaction. The
  // residual pool allowance can vary with the rest of the proposed score.
  action decide(fault: str): bool = {
    nondet restart = Set(true, false).oneOf()
    nondet limit = Set(4, 6).oneOf()
    val p = if (restart) fresh(s.grant) else { ...s.play, score: s.grant }
    val need = if (fault == "oldEnd" and p.mode == Ended) max2(work(p), 2 * cost(p.score))
               else if (fault == "omitCarry") budget({ ...p, batch: None })
               else if (fault == "currentOnly") work(p)
               else if (fault == "repeatCarry") max2(budget(p), 2 * reads(firstRow(p)))
               else if (fault == "dedup" and secondRow(p) != 0 and secondRow(p) == firstRow(p))
                    budget({ ...p, batch: Rows({ first: Following(firstRow(p)), second: Empty }) })
               else budget(p)
    val accept = need <= limit
    val post = if (accept) p else if (fault == "flushReject") fresh(s.play.score) else s.play
    val isTail = match post.a { | Releasing(_) => true | _ => false }
    val held = if (fault == "grantCarry") live({ ...post, batch: None })
               else if (fault == "grantTail" and isTail)
                    live({ ...post, a: Idle }) else live(post)
    val free = slots.exclude(held)
    // Expose exhaustion instead of disabling the decision with an empty choice.
    nondet g = (if (free == Set()) Set(0) else free).oneOf()
    s' = { ...s, play: post, grant: g, reserved: if (accept) need else s.reserved,
           broken: s.broken or (not(accept) and post != s.play) or (accept != (oracle(p) <= limit)) }
  }
  action protocol(fault: str): bool = any {
    render(fault), drain(fault), all { s.grant != 0, decide(fault) },
    all { s.play.mode != Ended,
          s' = { ...s, play: { ...s.play, mode: if (s.play.mode == Playing) Paused else Playing } } }
  }
  action step = protocol("normal")
  action oldEnd = protocol("oldEnd")
  action dropLast = protocol("dropLast")
  action mixed = protocol("mixed")
  action dedup = protocol("dedup")
  action grantCarry = protocol("grantCarry")
  action grantTail = protocol("grantTail")
  action retarget = protocol("retarget")
  action replay = protocol("replay")
  action staleSteal = protocol("staleSteal")
  action dropRelease = protocol("dropRelease")
  action flushReject = protocol("flushReject")
  action omitCarry = protocol("omitCarry")
  action repeatCarry = protocol("repeatCarry")
  action currentOnly = protocol("currentOnly")
  val hasGrant = s.grant != 0
  val noFinalCarry = s.play.mode != Ended or s.play.batch == None
  val safe = hasGrant and not(s.broken) and not(live(s.play).contains(s.grant)) and
    Set(firstRow(s.play), secondRow(s.play)).exclude(Set(0)).size() <= 1 and
    live(s.play).size() <= 4 and
    work(s.play) <= s.reserved and budget(s.play) <= s.reserved and
    budget(s.play) == oracle(s.play)
  val noHeldCarry = not(s.play.mode == Paused and firstRow(s.play) != 0 and secondRow(s.play) != 0 and
    live(s.play).size() == 4 and hasGrant)
  // Restrict the witness to one batch, an intervening edit and a final drain.
  // Otherwise two direct starts could satisfy the same postcondition.
  action finalBatch = any {
    all { s.play.batch == None, s.play.score == 3, s.play.a == Idle, s.play.b == Idle,
          render("normal") },
    all { s.play.mode == Ended, s.play.batch != None, s.play.score == 3, decide("normal") },
    all { s.play.batch != None, s.play.score == 1, drain("normal") },
    s' = s
  }
  val noEndTransfer = not(s.play.mode == Ended and s.play.a == Active(Following(3)) and
    s.play.b == Active(Following(3)) and s.play.score == 1)
  val noSharedTail = not(s.play.a == Releasing(Following(3)) and
    s.play.b == Active(Following(3)) and s.play.score == 1)
}
