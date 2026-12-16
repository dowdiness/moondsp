module arena {
  // A session starts after the initial grant. Zero is not a slot.
  // followers.qnt refines tails into voices and a single batch of carry.
  type Roots = { score: int, tails: Set[int] }
  pure def live(r: Roots): Set[int] = r.tails.union(Set(r.score)).exclude(Set(0))
  pure val empty = { score: 0, tails: Set() }
  type State = {
    n: int, word: int, worker: str, writer: int, sealed: bool, stopped: bool,
    readers: Roots, invalid: bool, reply: str, nextSlot: int,
    base: int, complete: Set[int], restart: bool, compared: bool, fresh: bool,
    // Ghost state: independent outstanding request and decision accounting.
    pending: int, decided: bool, previous: int, broken: bool
  }
  var s: State
  val slots = 1.to(s.n)
  action start(n: int): bool = s' = {
    n: n, word: 1, worker: "ready", writer: 1, sealed: false, stopped: false,
    readers: empty, invalid: false, reply: "none", nextSlot: 0,
    base: 0, complete: Set(), restart: false, compared: false, fresh: false,
    pending: 0, decided: false, previous: 0, broken: false
  }
  action init = any { start(2), start(3), start(4) }
  action collect = all { s.worker == "wait", s.word > 0, not(s.stopped),
    s' = { ...s, worker: "ready", writer: s.word, pending: 0,
           decided: false, previous: 0, sealed: false,
           broken: s.broken or not(s.decided) or s.reply == "none" } }

  action produce(fault: str): bool = all {
    not(s.stopped),
    any {
      all { s.worker == "ready", {
            nondet restart = Set(false, true).oneOf()
            s' = { ...s, worker: "writing", sealed: false, restart: restart,
                   complete: s.complete.exclude(Set(s.writer)), fresh: false } } },
      all { s.worker == "writing", s' = { ...s, worker: "sealed", sealed: true,
            complete: s.complete.union(Set(s.writer)) } },
      all { s.worker == "sealed", not(s.restart), s.base != 0, not(s.compared), {
            nondet i = (if (fault == "readTail") live(s.readers) else Set(s.base)).oneOf()
            s' = { ...s, compared: true, fresh: i == s.readers.score,
                   broken: s.broken or not(s.complete.contains(i)) or i == s.writer or i != s.base } } },
      all { fault == "unsealedRead", s.worker == "sealed", {
            nondet i = slots.exclude(Set(s.writer)).oneOf()
            s' = { ...s, broken: s.broken or not(s.complete.contains(i)) } } },
      all { fault == "overwrite", s.worker == "wait", not(s.decided), s.compared,
            s' = { ...s, fresh: false } },
      all { s.worker == "writing" or s.worker == "sealed",
            s' = { ...s, worker: "ready", sealed: false, fresh: false,
                   compared: fault == "stalePredecessor" and s.compared } },
      all { (s.worker == "sealed" and (s.restart or s.base == 0 or s.compared or fault == "partial")) or (fault == "earlyImage" and s.worker == "writing"),
            s' = { ...s, worker: "wait", writer: 0, word: -s.writer,
                   pending: s.writer, previous: s.readers.score, decided: false } },
      collect,
      all { fault == "retry", s.worker == "wait", s.word < 0,
            s' = { ...s, worker: "writing", writer: -s.word, sealed: false } },
      all { fault != "preReserve", s' = { ...s, stopped: true } }
    }
  }
  // n-2 tail generations leave room for the score and the writer.
  action advance(post: Roots): bool = s' = { ...s, readers: post,
    broken: s.broken or post.score != s.readers.score
                     or not(live(post).subseteq(live(s.readers))) }
  action audio(fault: str): bool = {
    val r = s.readers
    nondet i = r.tails.union(Set(0)).oneOf()
    any {
      advance({ ...r, tails: r.tails.exclude(Set(i)) }),
      all { r.score != 0, r.tails.size() < s.n - 2,
            advance({ ...r, tails: r.tails.union(Set(r.score)) }) },
      all { fault == "promoteTail", i != 0, advance({ ...r, score: i }) }
    }
  }

  action decide(fault: str): bool = all {
    s.word < 0, s.nextSlot == 0 or fault == "twice",
    fault != "preReserve" or slots.exclude(live(s.readers).union(Set(-s.word))).size() > 0,
    {
      nondet accept = Set(false, true).oneOf()
      val candidate = -s.word
      val target = if (s.restart) { ...empty, score: candidate }
                   else { ...s.readers, score: candidate }
      val result = if (s.invalid) "expired" else if (accept) "accept" else "reject"
      val post = if (result == "accept") target else if (fault == "badReject") empty else s.readers
      val held = if (fault == "forgetVoice") Set(post.score) else live(post)
      nondet grant = slots.exclude(held).oneOf()
      val base = if (fault == "earlyGrant") s.base
                 else if (fault == "rejectBase" and result == "reject") candidate
                 else if (fault == "expireBase" and result == "expired") 0
                 else post.score
      s' = { ...s, readers: post, nextSlot: grant, invalid: false,
             base: base, compared: false, fresh: false,
             reply: if (fault == "earlyAck") "none" else result,
             broken: s.broken or s.decided or candidate != s.pending or not(s.sealed)
                     or (not(s.restart) and s.readers.score != 0 and not(s.fresh))
                     or (result != "accept" and post != s.readers), decided: true }
    }
  }
  action ack = all {
    s.nextSlot != 0,
    s' = { ...s, word: s.nextSlot, nextSlot: 0 }
  }
  action protocol(fault: str): bool = any {
    produce(fault), audio(fault), decide(fault), ack,
    all { fault != "preReserve", s.word < 0, s.nextSlot == 0, s' = { ...s, invalid: true } },
    all { fault == "reconnect", s.stopped, s.word > 0, s.pending == 0, s' = { ...s, stopped: false, word: 1,
      worker: "ready", writer: 1, pending: 0, decided: false, nextSlot: 0 } }
  }
  action step = protocol("normal")
  action promoteTail = protocol("promoteTail")
  action readTail = protocol("readTail")
  action rejectBase = protocol("rejectBase")
  action expireBase = protocol("expireBase")
  action earlyGrant = protocol("earlyGrant")
  action unsealedRead = protocol("unsealedRead")
  action stalePredecessor = protocol("stalePredecessor")
  action partial = protocol("partial")
  action overwrite = protocol("overwrite")
  action earlyImage = protocol("earlyImage")
  action forgetVoice = protocol("forgetVoice")
  action retry = protocol("retry")
  action earlyAck = protocol("earlyAck")
  action badReject = protocol("badReject")
  action reconnect = protocol("reconnect")
  action twice = protocol("twice")
  action preReserve = protocol("preReserve")

  val roots = live(s.readers)
  val grantSet = if (s.word > 0) Set(s.word) else Set()
  val flight = if (s.word < 0 and s.nextSlot == 0) Set(-s.word) else Set()
  val reserved = if (s.nextSlot == 0) Set() else Set(s.nextSlot)
  val accounted = roots.union(grantSet).union(flight).union(reserved)
  val idle = slots.exclude(accounted)
  val partition = accounted.subseteq(slots) and
    roots.size() + grantSet.size() + flight.size() + reserved.size() + idle.size() == slots.size()
  val exclusive = (s.writer == 0 or grantSet.contains(s.writer)) and
    not(roots.contains(s.writer)) and (s.word > 0 or s.writer == 0)
  val delivery = (s.worker == "wait") == (s.pending != 0) and
    (s.word > 0 or (s.pending == -s.word and s.sealed)) and
    (s.pending == 0 or s.decided == (s.word > 0 or s.nextSlot != 0)) and
    (not(s.decided) or (s.reply != "none" and
      s.readers.score == (if (s.reply == "accept") s.pending else s.previous)))
  val capacity = roots.size() < slots.size() and
    (s.nextSlot == 0 or not(roots.contains(s.nextSlot))) and
    (s.word < 0 or not(roots.contains(s.word)))
  val validReads = roots.subseteq(s.complete) and s.base == s.readers.score and
    (s.word > 0 or s.decided or
      (s.compared == (not(s.restart) and s.previous != 0) and s.fresh == s.compared))
  val safe = not(s.broken) and partition and exclusive and delivery and capacity and validReads
  val noConcurrent = not(s.worker == "sealed" and s.fresh and roots.size() == 3)
  val noFull = not(roots.size() == 3 and s.restart and s.word < 0 and not(s.decided))
  val noReturn = not(s.decided and s.reply == "reject" and s.word == s.pending and roots.size() == 3)
  val noReuse = not(s.decided and s.reply == "accept" and s.previous == s.word and s.word > 0)
  val noStopAck = not(s.stopped and s.pending != 0 and s.word > 0 and s.reply == "accept")
  val noExpiry = not(s.decided and s.reply == "expired" and s.base != 0)
  temporal responds = (weakFair(decide("normal"), s) and weakFair(ack, s)).implies(
    leadsTo(s.word < 0, s.word > 0))
  temporal drains = (weakFair(decide("normal"), s) and weakFair(ack, s) and weakFair(collect, s)).implies(
    leadsTo(s.pending != 0, s.pending == 0 or s.stopped))
  temporal preResponds = (weakFair(decide("preReserve"), s) and weakFair(ack, s)).implies(
    leadsTo(s.word < 0, s.word > 0))
  temporal unconditional = leadsTo(s.word < 0, s.word > 0)
}
