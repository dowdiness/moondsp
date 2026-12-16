module publisher {
  type Writer = Available(int) | Published({base:int,id:int})
  type Mail = Idle | Working({id:int,next:int})
  type State = { m:Mail, w:Writer, sent:int, cut:int, building:int, image:int, ack:int, current:int, accepted:int, done:Set[int], ready:Set[int], bad:bool, layout:int }
  var s: State
  action init = s' = {m:Idle,w:Available(0),sent:0,cut:0,building:0,image:0,ack:0,current:0,accepted:0,done:Set(),ready:Set(),bad:false,layout:0}
  // Requests 2 and 3 share a declaration. Request 4 adds another sample.
  pure def required(i:int):int = if(i<2) 0 else if(i<4) 1 else 2
  pure def ids(i:int):Set[int] = Set(i).exclude(Set(0))
  val job = match s.m { | Idle => 0 | Working(j) => j.id }
  val queued = match s.m { | Idle => 0 | Working(j) => j.next }
  val advance = if(queued==0) Idle else Working({id:queued,next:0})
  val active = match s.w { | Available(_) => 0 | Published(p) => p.id }
  val base = match s.w { | Available(b) => b | Published(p) => p.base }
  action move(f:str):bool = any {
    all { s.sent < 4, val i = s.sent + 1
      s' = {...s, sent:i, m:if(job==0) Working({id:i,next:0}) else Working({id:job,next:i}),done:if(f=="lost") s.done else s.done.union(ids(queued))} },
    all {s.sent>s.cut, s' = {...s, cut:s.sent, current:0, done:s.done.union(ids(queued)),m:if(job==0) Idle else Working({id:job,next:0})}},
    progress(f), s'=s
  }
  action progress(f:str):bool = any {
    all {s.layout<2, s'={...s,layout:s.layout+1}},
    all {job!=0,s.building==0,job<=s.cut,s'={...s,m:advance,done:s.done.union(ids(job))}},
    all {job>s.cut,active==0,s.building==0,required(job)<=s.layout or f=="early",s'={...s,building:job}},
    all {s.building!=0,s'={...s,building:0,m:advance,ready:s.ready.union(ids(job))}},
    all {s.building!=0,s'={...s,building:0,m:advance,w:Published({base:base,id:job}),image:job}},
    all {active!=0,s.ack==0,f=="escape",s'={...s,image:0}},
    all {active!=0,s.ack==0,
      nondet ok = Set(true,false).oneOf()
      val take = ok and (active>s.cut or f=="late")
      s'={...s,ack:if(take) 1 else 2,current:if(take) active else s.current,accepted:if(take) active else s.accepted,
         ready:if(active>s.cut) s.ready.union(ids(active)) else s.ready,done:if(active<=s.cut) s.done.union(ids(active)) else s.done} },
    all {job>s.cut,required(job)<=s.layout,s.ack!=0,s'={...s,ack:0,w:Available(if(s.ack==1 or f=="reject") active else base)}},
    all {s.ready.size()>0,nondet i=s.ready.oneOf()
      s'={...s,ready:s.ready.exclude(Set(i)),done:s.done.union(ids(i)),bad:f=="stale" and i<=s.cut}}
  }
  temporal settles = weakFair(progress("ok"),s).implies(eventually(always(s.done == 1.to(s.sent))))
  action step = move("ok")
  action lost = move("lost")
  action escape = move("escape")
  action late = move("late")
  action reject = move("reject")
  action stale = move("stale")
  action early = move("early")
  val unacked = if(s.ack==0) ids(active) else Set()
  val safe = not(s.bad) and (s.current==0 or s.current>s.cut) and (active==0 or s.image==active) and
    required(active)<=s.layout and required(s.current)<=s.layout and
    (if(s.ack==1) active else base)==s.accepted and (s.building==0 or (s.building==job and active==0)) and
    (queued==0 or (job!=0 and queued==s.sent and queued>s.cut)) and
    s.done.union(s.ready).union(unacked).union(ids(job)).union(ids(queued))==1.to(s.sent) and
    s.done.size()+s.ready.size()+unacked.size()+ids(job).size()+ids(queued).size()==s.sent
  val cold = not(s.cut>0 and s.ack==1 and s.current==0 and job>s.cut and queued!=0)
  val noWait = not(s.current!=0 and job>s.cut and required(job)>s.layout)
}
