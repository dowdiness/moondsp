///|
fn test_stereo_buf(n : Int32) -> StereoBuffer {
  try! StereoBuffer(left=AudioBuffer::filled(n), right=AudioBuffer::filled(n))
}

///|
/// Verify every structural invariant of `SampleStore`'s arena and descriptors.
fn assert_store_invariants(store : SampleStore) -> Unit raise {
  let nblocks = store.blocks.length()
  assert_true(store.used >= 0 && store.used <= nblocks)
  // `order` must be a permutation of `0..<nblocks`.
  let seen = FixedArray::make(nblocks, false)
  for i in 0..<nblocks {
    let id = store.order[i].0
    assert_true(id >= 0 && id < nblocks)
    assert_true(!seen[id])
    seen[id] = true
  }
  // Occupied prefix `order[0..<used]` must be sorted, non-overlapping, in-bounds.
  let occupied = FixedArray::make(nblocks, false)
  let mut cursor = 0
  for i in 0..<store.used {
    let id = store.order[i].0
    let b = store.blocks[id]
    assert_true(b.capacity > 0)
    assert_true(b.start >= cursor)
    assert_true(b.start + b.capacity <= store.memory.length())
    cursor = b.start + b.capacity
    occupied[id] = true
  }
  // Every Reserved/Published slot must reference an occupied block.
  for slot in store.slots {
    match slot {
      Reserved(id) | Published(id) => assert_true(occupied[id.0])
      Empty | Silent(_) => ()
    }
  }
  // Active write transaction block must be occupied.
  if store.transaction.kind is (WritingNew | WritingReserved) {
    assert_true(occupied[store.transaction.block.0])
  }
}

///|
test "reservation cannot be read as published PCM even during pending writes" {
  let store = try! SampleStore(
    max_entries=2,
    max_frames=FrameCount(8),
    capacity=ScalarCount(16),
  )
  assert_eq(store.reserve(id=0, layout=Stereo, frames=FrameCount(4)), None)
  assert_true(!store.has(id=0))
  assert_store_invariants(store)

  // Begin and write all scalars without committing.
  assert_eq(
    store.begin(
      id=0,
      layout=Stereo,
      frames=FrameCount(2),
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  for s in [1.0F, -1.0F, 2.0F, -2.0F] {
    assert_eq(store.append(s), None)
  }
  assert_true(!store.has(id=0))
  let player = SamplePlayer(store)
  let out = test_stereo_buf(2)
  assert_true(
    player.fill(out, number=SampleNumber::assume_valid(0), pitch=60, speed=1)
    is Mono,
  )
  assert_eq(out.left().get(0), 0.0F)
  assert_eq(out.right().get(0), 0.0F)

  // Abandoning keeps the reservation intact for a retry.
  store.abandon()
  assert_true(!store.has(id=0))
  assert_store_invariants(store)

  assert_eq(
    store.begin(
      id=0,
      layout=Stereo,
      frames=FrameCount(2),
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  for s in [3.0F, -3.0F, 4.0F, -4.0F] {
    assert_eq(store.append(s), None)
  }
  assert_true(store.commit())
  assert_true(store.has(id=0))
  assert_store_invariants(store)

  player.reset()
  assert_true(
    player.fill(out, number=SampleNumber::assume_valid(0), pitch=60, speed=1)
    is Stereo,
  )
  assert_eq(out.left().get(0), 3.0F)
  assert_eq(out.right().get(0), -3.0F)
}

///|
test "stale handle after incomplete scan never reads a newer recording and does not pin it" {
  // Exact 4-scalar arena with 1 entry so reusing the freed block is forced.
  let store = try! SampleStore(
    max_entries=1,
    max_frames=FrameCount(4),
    capacity=ScalarCount(8),
  )
  assert_eq(
    store.register(
      id=0,
      [10.0F, -10.0F, 20.0F, -20.0F],
      layout=Stereo,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  let missed_player = SamplePlayer(store)
  let out = test_stereo_buf(1)
  let n0 = SampleNumber::assume_valid(0)
  // Bind and read frame 0 of recording 1 (Stereo).
  assert_true(missed_player.fill(out, number=n0, pitch=60, speed=1) is Stereo)
  assert_eq(out.left().get(0), 10.0F)
  assert_eq(out.right().get(0), -10.0F)

  // Replace entry 0 with recording 2 (4 scalars -> takes the remaining half).
  assert_eq(
    store.register(
      id=0,
      [30.0F, 31.0F, 32.0F, 33.0F],
      layout=Mono,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  // Incomplete scan omits `missed_player` -> recording 1's block is reclaimed
  // and its generation increments.
  store.scan(() => ())
  assert_store_invariants(store)

  // Replace entry 0 with recording 3 -> reuses recording 1's exact descriptor/space.
  assert_eq(
    store.register(
      id=0,
      [99.0F, 98.0F, 97.0F, 96.0F],
      layout=Mono,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  // A stale handle must NOT read recording 3's PCM; it fails safe to silence
  // while preserving its original Stereo layout.
  assert_true(missed_player.fill(out, number=n0, pitch=60, speed=1) is Stereo)
  assert_eq(out.left().get(0), 0.0F)
  assert_eq(out.right().get(0), 0.0F)

  // Now test generation check BEFORE marking:
  // Re-bind a fresh player on recording 3, replace with recording 4, omit from
  // scan so recording 3's block is reclaimed, then reuse it for recording 5.
  let stale_marker = SamplePlayer(store)
  assert_true(stale_marker.fill(out, number=n0, pitch=60, speed=1) is Mono)
  assert_eq(out.left().get(0), 99.0F)
  // Reclaim recording 2 while keeping recording 3 pinned by stale_marker.
  store.scan(() => stale_marker.mark_samples())
  assert_eq(
    store.register(
      id=0,
      [50.0F, 51.0F, 52.0F, 53.0F],
      layout=Mono,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  store.scan(() => ())
  assert_eq(
    store.register(
      id=0,
      [70.0F, 71.0F, 72.0F, 73.0F],
      layout=Mono,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  // Replace recording 5 with empty silence so recording 5's block has NO live
  // owner except potentially a buggy stale mark.
  assert_eq(
    store.register(
      id=0,
      [],
      layout=Mono,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  // Scan calls `stale_marker.mark_samples()`: generation mismatch must prevent
  // pinning recording 5's block, so `used` drops to 0.
  store.scan(() => stale_marker.mark_samples())
  assert_eq(store.used, 0)
  assert_store_invariants(store)
}

///|
test "descriptor exhaustion and arena fragmentation recover cleanly after scan" {
  // 1 entry -> 4 * 1 + 4 = 8 descriptors, plenty of memory (64 scalars).
  let store = try! SampleStore(
    max_entries=1,
    max_frames=FrameCount(8),
    capacity=ScalarCount(64),
  )
  let n0 = SampleNumber::assume_valid(0)
  let out = test_stereo_buf(1)
  let players : Array[SamplePlayer] = []
  for gen in 0..<8 {
    let v = Float::from_int(gen + 1)
    assert_eq(
      store.register(
        id=0,
        [v, v + 0.5F],
        layout=Mono,
        root_pitch=@pitch.RootPitch::assume_valid(60),
      ),
      None,
    )
    let p = SamplePlayer(store)
    ignore(p.fill(out, number=n0, pitch=60, speed=1))
    assert_eq(out.left().get(0), v)
    players.push(p)
  }
  assert_eq(store.used, 8)
  // 9th descriptor cannot be allocated while all 8 generations are pinned.
  assert_eq(
    store.register(
      id=0,
      [9.0F, 9.5F],
      layout=Mono,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    Some(Limit(Memory)),
  )
  // Finish player 0's tail and scan -> frees 1 descriptor; 9th succeeds.
  ignore(players[0].fill(out, number=n0, pitch=60, speed=1))
  assert_eq(out.left().get(0), 1.5F)
  store.scan(() => {
    for p in players {
      p.mark_samples()
    }
  })
  assert_eq(store.used, 7)
  assert_eq(
    store.register(
      id=0,
      [9.0F, 9.5F],
      layout=Mono,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  assert_store_invariants(store)

  // Fragmentation: 3 adjacent 4-scalar blocks [A, B, C] in a 12-scalar arena.
  let frag = try! SampleStore(
    max_entries=3,
    max_frames=FrameCount(12),
    capacity=ScalarCount(12),
  )
  let p_b = SamplePlayer(frag)
  assert_eq(
    frag.register(
      id=0,
      [1.0F, 1.0F, 1.0F, 1.0F],
      layout=Mono,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  assert_eq(
    frag.register(
      id=1,
      [2.0F, 3.0F, 4.0F, 5.0F],
      layout=Mono,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  assert_eq(
    frag.register(
      id=2,
      [6.0F, 6.0F, 6.0F, 6.0F],
      layout=Mono,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  // Pin middle block B.
  ignore(p_b.fill(out, number=SampleNumber::assume_valid(1), pitch=60, speed=1))
  assert_eq(out.left().get(0), 2.0F)
  // Clear slots 0, 1, 2 to zero-length silence and scan while B is still pinned.
  for id in 0..<3 {
    assert_eq(
      frag.register(
        id~,
        [],
        layout=Mono,
        root_pitch=@pitch.RootPitch::assume_valid(60),
      ),
      None,
    )
  }
  frag.scan(() => p_b.mark_samples())
  assert_eq(frag.used, 1)
  // 8 scalars free total (4 before B, 4 after B), so a 6-scalar load fails
  // because PCM stays stationary, while a 4-scalar load fits the gap.
  assert_eq(
    frag.register(
      id=0,
      FixedArray::make(6, 7.0F),
      layout=Mono,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    Some(Limit(Memory)),
  )
  assert_eq(
    frag.register(
      id=0,
      FixedArray::make(4, 7.0F),
      layout=Mono,
      root_pitch=@pitch.RootPitch::assume_valid(60),
    ),
    None,
  )
  // Middle block B remained stationary and readable to its end.
  for expected in [3.0F, 4.0F, 5.0F] {
    ignore(
      p_b.fill(out, number=SampleNumber::assume_valid(1), pitch=60, speed=1),
    )
    assert_eq(out.left().get(0), expected)
  }
  assert_store_invariants(frag)
}

///|
priv struct ModelSlot {
  mut kind : Int32 // 0=empty, 1=reserved, 2=published, 3=silent
  mut rec_id : Int32
  mut layout : PcmLayout
  mut frames : Int32
}

///|
priv struct ModelPlayer {
  mut phase : Int32 // 0=idle, 1=playing, 2=finished
  mut entry : Int32
  mut rec_id : Int32
  mut layout : PcmLayout
  mut frames : Int32
  mut pos : Int32
  mut maybe_stale : Bool
}

///|
fn encode_sample(rec_id : Int32, frame : Int32, is_right : Bool) -> Float {
  let base = Float::from_int(rec_id * 16 + frame + 1)
  if is_right {
    -base
  } else {
    base
  }
}

///|
fn lcg_next(state : Ref[UInt32]) -> Int32 {
  state.val = state.val * 1664525U + 1013904223U
  ((state.val >> 16) & 0x7FFFU).reinterpret_as_int()
}

///|
test "randomized reserve, begin, append, abandon, commit, replace, reset, copy, and scan match reference model" {
  for seed in 1..<80 {
    let rng : Ref[UInt32] = {
      val: seed.reinterpret_as_uint() * 2654435761U + 1U,
    }
    let entries = 3
    let store = try! SampleStore(
      max_entries=entries,
      max_frames=FrameCount(6),
      capacity=ScalarCount(20),
    )
    let players = FixedArray::makei(4, _ => SamplePlayer(store))
    let m_slots = FixedArray::makei(entries, _ => {
      kind: 0,
      rec_id: 0,
      layout: Mono,
      frames: 0,
    })
    let m_players = FixedArray::makei(4, _ => {
      phase: 0,
      entry: 0,
      rec_id: 0,
      layout: Mono,
      frames: 0,
      pos: 0,
      maybe_stale: false,
    })
    let mut next_rec = 1
    let mut pending_entry = -1
    let mut pending_rec = 0
    let mut pending_layout : PcmLayout = Mono
    let mut pending_frames = 0
    let mut pending_written = 0
    let out = test_stereo_buf(2)

    for _step in 0..<80 {
      let op = lcg_next(rng) % 10
      match op {
        0 => {
          // Reserve
          let id = lcg_next(rng) % entries
          let layout : PcmLayout = if lcg_next(rng) % 2 == 0 {
            Mono
          } else {
            Stereo
          }
          let frames = lcg_next(rng) % 6 // includes 0
          if store.reserve(id~, layout~, frames=FrameCount(frames)) is None {
            assert_eq(m_slots[id].kind, 0)
            m_slots[id].kind = 1
          }
        }
        1 => {
          // Begin + partial/full append
          let id = lcg_next(rng) % entries
          let layout : PcmLayout = if lcg_next(rng) % 2 == 0 {
            Mono
          } else {
            Stereo
          }
          let frames = lcg_next(rng) % 5 // includes 0
          pending_entry = -1
          if store.begin(
              id~,
              layout~,
              frames=FrameCount(frames),
              root_pitch=@pitch.RootPitch::assume_valid(60),
            )
            is None {
            let rec_id = next_rec
            next_rec += 1
            pending_entry = id
            pending_rec = rec_id
            pending_layout = layout
            pending_frames = frames
            pending_written = 0
            let total = frames * layout.width()
            let to_write = if total == 0 {
              0
            } else {
              lcg_next(rng) % (total + 1)
            }
            for s in 0..<to_write {
              let frame = s / layout.width()
              let is_r = layout is Stereo && s % 2 == 1
              assert_eq(store.append(encode_sample(rec_id, frame, is_r)), None)
              pending_written += 1
            }
          }
        }
        2 =>
          // Finish appending and commit
          if pending_entry >= 0 {
            let total = pending_frames * pending_layout.width()
            while pending_written < total {
              let frame = pending_written / pending_layout.width()
              let is_r = pending_layout is Stereo && pending_written % 2 == 1
              assert_eq(
                store.append(encode_sample(pending_rec, frame, is_r)),
                None,
              )
              pending_written += 1
            }
            assert_true(store.commit())
            let slot = m_slots[pending_entry]
            if pending_frames == 0 {
              slot.kind = 3
              slot.layout = pending_layout
              slot.frames = 0
            } else {
              slot.kind = 2
              slot.rec_id = pending_rec
              slot.layout = pending_layout
              slot.frames = pending_frames
            }
            pending_entry = -1
          } else {
            assert_true(!store.commit())
          }
        3 => {
          // Abandon
          store.abandon()
          pending_entry = -1
        }
        4 => {
          // Atomic register (replace)
          let id = lcg_next(rng) % entries
          let layout : PcmLayout = if lcg_next(rng) % 2 == 0 {
            Mono
          } else {
            Stereo
          }
          let frames = lcg_next(rng) % 5
          let rec_id = next_rec
          let data = FixedArray::makei(frames * layout.width(), s => {
            let frame = s / layout.width()
            let is_r = layout is Stereo && s % 2 == 1
            encode_sample(rec_id, frame, is_r)
          })
          pending_entry = -1
          if store.register(
              id~,
              data,
              layout~,
              root_pitch=@pitch.RootPitch::assume_valid(60),
            )
            is None {
            next_rec += 1
            let slot = m_slots[id]
            if frames == 0 {
              slot.kind = 3
              slot.layout = layout
              slot.frames = 0
            } else {
              slot.kind = 2
              slot.rec_id = rec_id
              slot.layout = layout
              slot.frames = frames
            }
          }
        }
        5 | 6 => {
          // Fill 1 or 2 frames on a player and verify exact PCM / stale safety
          let pi = lcg_next(rng) % players.length()
          let mp = m_players[pi]
          let entry = if mp.phase == 1 && lcg_next(rng) % 3 != 0 {
            mp.entry
          } else {
            lcg_next(rng) % entries
          }
          let n = 1 + lcg_next(rng) % 2
          let layout = players[pi].fill(
            out,
            start=0,
            end_frame=n,
            number=SampleNumber::assume_valid(entry.to_double()),
            pitch=60,
            speed=1,
          )
          let changed = mp.phase == 0 || mp.entry != entry
          if changed {
            mp.entry = entry
            mp.maybe_stale = false
            let slot = m_slots[entry]
            if slot.kind == 2 {
              mp.phase = 1
              mp.rec_id = slot.rec_id
              mp.layout = slot.layout
              mp.frames = slot.frames
              mp.pos = 0
            } else if slot.kind == 3 {
              mp.phase = 2
              mp.layout = slot.layout
              mp.frames = 0
              mp.pos = 0
            } else {
              mp.phase = 2
              mp.layout = Mono
              mp.frames = 0
              mp.pos = 0
            }
          }
          assert_eq(layout, mp.layout)
          for j in 0..<n {
            let l = out.left().get(j)
            let r = out.right().get(j)
            if mp.phase == 1 && mp.pos < mp.frames {
              let exp_l = encode_sample(mp.rec_id, mp.pos, false)
              let exp_r = if mp.layout is Stereo {
                encode_sample(mp.rec_id, mp.pos, true)
              } else {
                exp_l
              }
              if mp.maybe_stale && l == 0.0F && r == 0.0F {
                // Reclaimed after an incomplete scan -> failed safe to silence!
                mp.phase = 2
              } else {
                // Must NEVER read another recording's PCM.
                assert_eq(l, exp_l)
                assert_eq(r, exp_r)
                mp.pos += 1
                if mp.pos >= mp.frames {
                  mp.phase = 2
                }
              }
            } else {
              assert_eq(l, 0.0F)
              assert_eq(r, 0.0F)
            }
          }
        }
        7 => {
          // Reset a player
          let pi = lcg_next(rng) % players.length()
          players[pi].reset()
          m_players[pi].phase = 0
          m_players[pi].maybe_stale = false
        }
        8 => {
          // Copy player state
          let dst = lcg_next(rng) % players.length()
          let src = lcg_next(rng) % players.length()
          players[dst].copy_state_from(players[src])
          m_players[dst].phase = m_players[src].phase
          m_players[dst].entry = m_players[src].entry
          m_players[dst].rec_id = m_players[src].rec_id
          m_players[dst].layout = m_players[src].layout
          m_players[dst].frames = m_players[src].frames
          m_players[dst].pos = m_players[src].pos
          m_players[dst].maybe_stale = m_players[src].maybe_stale
        }
        _ => {
          // Scan: 80% complete, 20% intentionally omit 1 player to stress generation checks
          let omit = if lcg_next(rng) % 5 == 0 {
            lcg_next(rng) % players.length()
          } else {
            -1
          }
          store.scan(() => {
            for i in 0..<players.length() {
              if i != omit {
                players[i].mark_samples()
              }
            }
          })
          if omit >= 0 && m_players[omit].phase == 1 {
            // If no other player shares the exact same rec_id, the omitted
            // player's block may have been reclaimed.
            let mut held_elsewhere = false
            for s in m_slots {
              if s.kind == 2 && s.rec_id == m_players[omit].rec_id {
                held_elsewhere = true
              }
            }
            for i in 0..<players.length() {
              if i != omit &&
                m_players[i].phase == 1 &&
                m_players[i].rec_id == m_players[omit].rec_id {
                held_elsewhere = true
              }
            }
            if !held_elsewhere {
              m_players[omit].maybe_stale = true
            }
          }
        }
      }
      // Verify `has(id)` matches reference model and all store invariants hold.
      for id in 0..<entries {
        let expected_has = m_slots[id].kind == 2 || m_slots[id].kind == 3
        assert_eq(store.has(id~), expected_has)
      }
      assert_store_invariants(store)
    }
  }
}
