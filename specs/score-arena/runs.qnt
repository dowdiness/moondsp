module runs {
  // Project the mailbox onto run ownership. A close can precede suspension,
  // with no intervening callback. The next operation observes the latest cut.
  type State = { epoch:int, seen:int, selected:int, playing:bool, base:int,
    compiling:int, published:int, restart:bool, bad:bool }
  var s:State
  action init = s' = { epoch:1, seen:1, selected:0, playing:false, base:0,
    compiling:0, published:0, restart:false, bad:false }
  action close = all { s.epoch < 3, s' = { ...s, epoch:s.epoch+1 } }
  action compile = all { s.compiling == 0, s.published == 0,
    nondet start = Set(false,true).oneOf()
    s' = { ...s, compiling:s.epoch, restart:start } }
  action publish = all { s.compiling != 0,
    s' = { ...s, published:s.compiling, compiling:0 } }
  pure def enter(x:State, fault:str):State =
    if (x.seen == x.epoch) x else
      { ...x, seen:x.epoch, selected:if (fault == "retain") x.selected else 0,
        playing:false, base:if (fault == "clearBase") 0 else x.base }
  action transport(fault:str):bool = {
    nondet sender = 1.to(s.epoch).oneOf()
    nondet play = Set(false,true).oneOf()
    val x = if (fault == "late") s else enter(s, fault)
    val valid = sender == s.epoch or fault == "stale"
    s' = { ...x, playing:if (valid) play and x.selected != 0 else x.playing,
      bad:x.base != s.base or (valid and sender != s.epoch) or
        (valid and x.selected != 0 and x.selected != s.epoch) }
  }
  action render(fault:str):bool = {
    val x = if (fault == "idle" and s.published == 0) s else enter(s, fault)
    val accepted = x.published != 0 and (x.published == x.epoch or fault == "expired")
    val music = if (accepted) x.published else x.selected
    val play = x.playing or (accepted and (x.restart or (fault == "phase" and s.playing)))
    s' = { ...x, selected:music, playing:play,
      published:if (fault == "stall" and not(play)) x.published else 0,
      base:if (accepted) music else x.base,
      bad:x.base != s.base or (music != 0 and music != x.epoch) or
        (s.seen != s.epoch and play and not(accepted and x.restart)) }
  }
  action transition(f:str):bool = any {close, compile, publish, transport(f), render(f)}
  action step = transition("normal")
  action retain = transition("retain")
  action late = transition("late")
  action stale = transition("stale")
  action idle = transition("idle")
  action expired = transition("expired")
  action clearBase = transition("clearBase")
  action phase = transition("phase")
  action stall = transition("stall")
  val safe = not(s.bad) and (s.selected == 0 or s.selected == s.seen) and
    (not(s.playing) or s.selected != 0) and (s.published == 0 or s.compiling == 0)
  temporal returned = always(eventually(s.published == 0))
  temporal drains = weakFair(render("normal"),s).implies(returned)
  temporal stalled = weakFair(render("stall"),s).implies(returned)
}
