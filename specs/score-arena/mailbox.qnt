module mailbox {
  // Monotone ordinals stand for (run, request). cut is the last stopped id.
  type State = { sent:int, cut:int, busy:int, next:int, published:int,
    ack:int, replies:Set[int], done:Set[int], decided:Set[int],
    replaced:Set[int], delivered:Set[int], bad:bool }
  var s: State
  action init = s' = { sent:0, cut:0, busy:0, next:0, published:0,
    ack:0, replies:Set(), done:Set(), decided:Set(), replaced:Set(),
    delivered:Set(), bad:false }
  pure def ids(i:int):Set[int] = Set(i).exclude(Set(0))
  action submit(f:str):bool = all {
    s.sent < 4,
    val i = s.sent + 1
    val dropped = ids(s.next)
    s' = { ...s, sent:i, busy:if (s.busy == 0) i else s.busy,
      next:if (s.busy == 0) 0 else i,
      done:if (f == "lost") s.done else s.done.union(dropped),
      replaced:s.replaced.union(dropped) }
  }
  action stop = all {
    s.cut < s.sent,
    s' = { ...s, cut:s.sent, next:0, done:s.done.union(ids(s.next)) }
  }
  action worker = all {
    s.busy != 0,
    any {
      all { s.busy <= s.cut,
        s' = { ...s, busy:s.next, next:0, done:s.done.union(ids(s.busy)) } },
      all { s.busy > s.cut, s.published == 0,
        // Only the next compilation needs to collect the previous decision.
        if (s.ack != 0) s' = { ...s, ack:0 }
        else any {
          s' = { ...s, busy:s.next, next:0, replies:s.replies.union(ids(s.busy)) },
          s' = { ...s, busy:s.next, next:0, published:s.busy }
        } }
    }
  }
  action decide(f:str):bool = all {
    s.published != 0,
    val i = s.published
    val expired = i <= s.cut
    s' = { ...s, published:if (f == "twice") i else 0, ack:i,
      decided:s.decided.union(ids(i)), bad:s.decided.contains(i),
      replies:if (expired) s.replies else s.replies.union(ids(i)),
      done:if (expired) s.done.union(ids(i)) else s.done }
  }
  action deliver(f:str):bool = {
    nondet i = s.replies.oneOf()
    val send = i > s.cut or f == "stale"
    s' = { ...s, replies:s.replies.exclude(ids(i)), done:s.done.union(ids(i)),
      delivered:if (send) s.delivered.union(ids(i)) else s.delivered,
      bad:send and i <= s.cut }
  }
  action progress(f:str):bool = any { worker, decide(f), deliver(f) }
  action transition(f:str):bool = any { submit(f), stop, progress(f), s' = s }
  action step = transition("normal")
  action lost = transition("lost")
  action twice = transition("twice")
  action stale = transition("stale")
  val pending = ids(s.busy).union(ids(s.next)).union(ids(s.published)).union(s.replies)
  val safe = not(s.bad) and s.done.union(pending) == 1.to(s.sent) and
    s.done.size() + s.replies.size() + ids(s.busy).size() + ids(s.next).size() +
      ids(s.published).size() == s.sent and
    s.replaced.intersect(s.decided.union(s.delivered)) == Set() and
    (s.next == 0 or (s.next == s.sent and s.busy != 0)) and
    (s.ack == 0 or s.published == 0)
  temporal settles = weakFair(progress("normal"), s).implies(
    eventually(always(s.done == 1.to(s.sent))))
  val noLazy = not(s.ack != 0 and s.done.size() == 4 and s.replaced.size() > 0)
}
