///|
/// A scheduler over `pool_count` test pools playing note `i`, at pitch
/// 60 + `i`, on pool `routes[i]`. The note after them plays on pool `stray`
/// of another `VoicePools`, or, without `stray`, on a pool added to the
/// scheduler's own `VoicePools` after construction. `others` holds those
/// pools.
priv struct RouteFixture {
  sched : @scheduler.PatternScheduler
  pools : Array[@moondsp.VoicePool]
  others : Array[@moondsp.VoicePool]
}

///|
fn route_fixture(
  pool_count : Int32,
  routes : Array[Int32],
  stray~ : Int32?,
) -> RouteFixture raise {
  let (first, _, ctx) = make_test_pool()
  let voice_pools = @scheduler.VoicePools::VoicePools()
  let pools = [first]
  for _ in 1..<pool_count {
    let (pool, _, _) = make_test_pool()
    pools.push(pool)
  }
  let ids = pools.map(pool => voice_pools.add(pool))
  let others = []
  let foreign = @scheduler.VoicePools::VoicePools()
  let foreign_ids = []
  for _ in 0..<pool_count {
    let (pool, _, _) = make_test_pool()
    others.push(pool)
    foreign_ids.push(foreign.add(pool))
  }
  let stray_id = match stray {
    Some(index) => Some(foreign_ids[index])
    None => None
  }
  let mut late_id = None
  let sched = @scheduler.PatternScheduler::PatternScheduler(
    tempo=@transport.Tempo(120.0),
    ctx~,
    pools=voice_pools,
    route=sound => {
      guard sound is Note(_, pitch~) else { abort("only notes play") }
      let index = (pitch - 60.0).to_int()
      match (stray_id, late_id) {
        (Some(id), _) if index == routes.length() => id
        (_, Some(id)) if index == routes.length() => id
        _ => ids[routes[index]]
      }
    },
  )
  if stray is None {
    let (pool, _, _) = make_test_pool()
    others.push(pool)
    late_id = Some(voice_pools.add(pool))
  }
  { sched, pools, others, }
}

///|
/// Notes 0 to `count` - 1 together, silence when `count` is 0.
fn route_doc(count : Int32) -> @scheduler.PlaybackSnapshot raise {
  let root = pid("route-root")
  let doc = if count == 0 {
    @pattern.PatternDoc::silence(id=root)
  } else {
    @pattern.PatternDoc::stack(
      id=root,
      docs=Array::makei(count, i => {
        note_doc(pid("route-note-\{i}"), 60.0 + i.to_double())
      }),
    )
  }
  @scheduler.PlaybackSnapshot::pattern(doc.lower().looping().unwrap())
}

///|
fn voices_on(pools : Array[@moondsp.VoicePool], index : Int32) -> Int32 {
  pools[index].active_voice_count()
}

///|
/// One to four pools and up to four notes, each routed to a random pool:
/// every onset starts a voice on exactly the pool its id names.
fn notes_play_on_their_pools(seed : Int32) -> Bool raise {
  let gen = SchedulerGen(seed)
  let pool_count = 1 + gen.next(4)
  let routes = Array::makei(1 + gen.next(4), _ => gen.next(pool_count))
  let fixture = route_fixture(pool_count, routes, stray=None)
  fixture.sched.queue_playback_snapshot(route_doc(routes.length()))
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)
  assert_true(
    fixture.sched.render_block(output=@moondsp.StereoBuffer(left~, right~))
    is None,
  )
  for index in 0..<pool_count {
    let expected = for route in routes; total = 0 {
      continue total + (if route == index { 1 } else { 0 })
    } nobreak {
      total
    }
    guard voices_on(fixture.pools, index) == expected else { return false }
  }
  fixture.sched.rejected_note_count() == 0
}

///|
test "prop: each onset starts a voice on exactly the pool its id names" {
  @qc.quick_check_fn(
    seed => notes_play_on_their_pools(seed) catch { _ => false },
    max_success=100,
  )
}

///|
/// Up to three routed notes and one more whose id comes from another
/// `VoicePools`, or was added after construction: that note starts no voice
/// anywhere and counts once as rejected, and the block sounds exactly as
/// one without it.
fn misrouted_note_is_rejected(seed : Int32) -> Bool raise {
  let gen = SchedulerGen(seed)
  let pool_count = 1 + gen.next(4)
  let routes = Array::makei(gen.next(4), _ => gen.next(pool_count))
  let stray = if gen.next(2) == 0 { None } else { Some(gen.next(pool_count)) }
  let fixture = route_fixture(pool_count, routes, stray~)
  let reference = route_fixture(pool_count, routes, stray=None)
  fixture.sched.queue_playback_snapshot(route_doc(routes.length() + 1))
  reference.sched.queue_playback_snapshot(route_doc(routes.length()))
  let left = @moondsp.AudioBuffer::filled(128)
  let right = @moondsp.AudioBuffer::filled(128)
  let expected_left = @moondsp.AudioBuffer::filled(128)
  let expected_right = @moondsp.AudioBuffer::filled(128)
  for _ in 0..<2 {
    assert_true(
      fixture.sched.render_block(output=@moondsp.StereoBuffer(left~, right~))
      is None,
    )
    assert_true(
      reference.sched.render_block(
        output=@moondsp.StereoBuffer(left=expected_left, right=expected_right),
      )
      is None,
    )
    for i in 0..<128 {
      guard left.get(i) == expected_left.get(i) &&
        right.get(i) == expected_right.get(i) else {
        return false
      }
    }
  }
  for index in 0..<pool_count {
    guard voices_on(fixture.pools, index) == voices_on(reference.pools, index) else {
      return false
    }
  }
  for pool in fixture.others {
    guard pool.active_voice_count() == 0 else { return false }
  }
  fixture.sched.rejected_note_count() == 1
}

///|
test "prop: a note routed to a pool the scheduler does not play is rejected" {
  @qc.quick_check_fn(
    seed => misrouted_note_is_rejected(seed) catch { _ => false },
    max_success=100,
  )
}
