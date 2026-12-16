module binding {
  // Physical NoteRow identities are independent of immutable arena slots.
  type Row = { id: int, image: int }
  type Reader = Quiet | PerKey | Bound({ row: int, expected: int })
  type Channel = { held: Row, reader: Reader, tail: bool }
  type Pending = Free(int) | Carry(Row)
  type Phase = Running | Silenced | Detached
  type State = { a: Channel, b: Channel, pending: Pending, base: int,
                 grant: int, phase: Phase, bad: bool }
  var s: State
  pure def vacant(r: int): Row = { id:r, image:0 }
  pure def empty(r: int): Channel = { held:vacant(r), reader:Quiet, tail:false }
  pure def row(p: Pending): Row = match p { Free(i) => vacant(i) | Carry(r) => r }
  pure def stop(c: Channel): Channel = { ...c, reader:Quiet, tail:false }
  pure def matches(c: Channel): bool = match c.reader {
    | Bound(t) => t.row == c.held.id and t.expected == c.held.image and t.expected != 0
    | PerKey => true
    | Quiet => not(c.tail)
  }
  pure def refs(st: State): Set[int] = Set(st.base,st.a.held.image,st.b.held.image,row(st.pending).image).exclude(Set(0))
  action init = s' = {a:empty(1),b:empty(2),pending:Free(3),base:1,grant:2,phase:Running,bad:false}

  // One writer grant at a time. The next grant is chosen from the post-edit census.
  action publish(fault:str):bool = {
    nondet accept = Set(true,false).oneOf()
    val post = if (accept) { ...s,base:s.grant } else s
    val census = if (fault == "omitTail" and post.a.tail) { ...post,a:empty(post.a.held.id) }
      else if (fault == "omitCarry") { ...post,pending:Free(row(post.pending).id) } else post
    nondet g = 1.to(5).exclude(refs(census)).oneOf()
    s' = { ...post,grant:g }
  }

  action channel(fault:str):bool = {
    nondet left = Set(false,true).oneOf()
    val c = if (left) s.a else s.b
    val other = if (left) s.b else s.a
    def replaceVoice(x:Channel):State = if (left) { ...s,a:x } else { ...s,b:x }
    any {
      // Release keeps the original signal. Finishing/foreign onset disconnects
      // the voice first; refresh may free the old row only afterwards.
      all { c.reader != Quiet, not(c.tail), s' = replaceVoice({ ...c,tail:true,
        held:if (fault == "release") vacant(c.held.id) else c.held }) },
      s' = replaceVoice(stop(c)),
      s' = replaceVoice({ ...c,reader:PerKey,tail:false }),
      all { c.reader == Quiet or c.reader == PerKey,
            s' = replaceVoice({ ...c,held:vacant(c.held.id) }) },
      match s.pending {
        | Free(_) => s' = s
        | Carry(q) => {
          nondet success = Set(true,false).oneOf()
          val expected = if (q.image == 0) Quiet else Bound({row:q.id,expected:q.image})
          val chosen = if (fault == "foreign" and other.reader != Quiet) other.reader
            else if (fault == "steal" and c.reader != Quiet) c.reader else expected
          val after = if (success) {held:q,reader:chosen,tail:false}
            else if (fault == "reject") stop(c) else c
          val spare = if (success and fault != "alias") c.held.id else q.id
          val post = replaceVoice(after)
          s' = { ...post,pending:Free(spare),bad:if (success) chosen != expected else after != c }
        }
      }
    }
  }
  action transition(fault:str):bool = match s.phase {
    | Running => any {
        publish(fault), channel(fault),
        all { s.pending == Free(row(s.pending).id), {
          nondet dynamic = Set(false,true).oneOf()
          s' = { ...s,pending:Carry({id:row(s.pending).id,image:if (dynamic) s.base else 0}) }
        } },
        // This intermediate state makes ordering observable even if the
        // public restart operation never yields to another thread.
        s' = if (fault == "resetFirst") { ...s,phase:Silenced,a:{...s.a,held:vacant(s.a.held.id)},b:{...s.b,held:vacant(s.b.held.id)} }
             else { ...s,phase:Silenced,a:stop(s.a),b:stop(s.b) }
      }
    | Silenced => s' = { ...s,phase:Detached,a:empty(s.a.held.id),b:empty(s.b.held.id),pending:Free(row(s.pending).id) }
    | Detached => s' = { ...s,phase:Running }
  }
  action step = transition("normal")
  action resetFirst = transition("resetFirst")
  action release = transition("release")
  action reject = transition("reject")
  action steal = transition("steal")
  action foreign = transition("foreign")
  action alias = transition("alias")
  action omitTail = transition("omitTail")
  action omitCarry = transition("omitCarry")
  val safe = not(s.bad) and matches(s.a) and matches(s.b) and
    Set(s.a.held.id,s.b.held.id,row(s.pending).id) == Set(1,2,3) and
    not(refs(s).contains(s.grant)) and (s.phase != Detached or refs(s) == Set(s.base))
  pure def bound(c:Channel):bool = match c.reader { Bound(_) => true | _ => false }
  val noFull = refs(s).size() != 4 or not(s.a.tail and bound(s.a) and bound(s.b))
  val noShared = not(bound(s.a) and bound(s.b) and s.a.held.image == s.b.held.image and s.a.tail and not(s.b.tail))
}
