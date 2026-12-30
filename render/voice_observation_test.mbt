///|
/// Plays `source` for `blocks` with and without an observer, and checks that
/// the output is the same. `observe` gets the frame each slice starts at.
fn played_observed(
  source : String,
  blocks : Int32,
  observe : (Int32, @player.Onset, @moondsp.VoiceSlice) -> Unit,
  sounds~ : @sound_bank.Sounds = @presets.standard(),
) -> Array[(Float, Float)] raise {
  let outputs = [
    for observed in [false, true] => {
      let player = @render.player(sounds~)
      assert_true(player.set_gain(1.0))
      let mut start = 0
      if observed {
        player.observe_voices(
          Some((offset, onset, slice) => observe(start + offset, onset, slice)),
        )
      }
      player.compile(@mini.compile(source, catalog=sounds.catalog())).start()
      let output = []
      for _ in 0..<blocks {
        assert_true(player.process() is None)
        let block = player.output()
        for i in 0..<block.length() {
          output.push((block.left[i], block.right[i]))
        }
        start += block.length()
      }
      output
    }
  ]
  assert_true(outputs[0] == outputs[1])
  outputs[1]
}

///|
test "observed voices add up to the mix, with nesting, ducking and notes inside a block" {
  let source =
    #|bpm(137);
    #|let kick = s("bd*3").gain(0.8);
    #|let bass = note("A2*5").s("bass").gain(0.4).duck(0.7).pan(-0.4);
    #|let both = stack(kick, bass.gain(0.5));
    #|stack(both, bass, s("hh*7").gain(0.3).pan(sine.range(-1, 1)))
  let blocks = 700
  let sum = FixedArray::make(blocks * 128, (0.0, 0.0))
  let mut inline = 0
  let mut nested = 0
  let output = played_observed(source, blocks, (start, onset, slice) => {
    match onset.definition_count() {
      0 => inline += 1
      2 => nested += 1
      _ => ()
    }
    for i in 0..<slice.frames {
      let (left, right) = sum[start + i]
      sum[start + i] = (
        left + slice.left(i).to_double(),
        right + slice.right(i).to_double(),
      )
    }
  })
  assert_true(inline > 0 && nested > 0)
  for i, frame in output {
    let (left, right) = sum[i]
    assert_true((left - frame.0.to_double()).abs() < 1.0e-6)
    assert_true((right - frame.1.to_double()).abs() < 1.0e-6)
  }
}

///|
test "a stolen voice is reported under the note that took it" {
  // Panned fully apart, a slice reported under the wrong note sounds on the
  // wrong side.
  let source =
    #|bpm(240);
    #|let left = note("C2*16").s("pad").gain(0.5).release(8).pan(-1);
    #|let right = note("C4*15").s("pad").gain(0.5).release(8).pan(1);
    #|stack(left, right)
  let names = @mini.PlaybackInput::text(source).info().definitions()
  let left = names.search_by(item => item.1 == "left").map(i => names[i].0)
  let heard = [0, 0]
  let mut started = 0
  let mut misplaced = 0
  let sounding : Map[Int32, Int64] = Map([])
  ignore(
    played_observed(source, 1500, (_, onset, slice) => {
      let is_left = Some(onset.definition_serial(0)) == left
      if sounding.get(slice.slot) != Some(onset.atom()) {
        sounding[slice.slot] = onset.atom()
        started += 1
      }
      for i in 0..<slice.frames {
        let (own, other) = if is_left {
          (slice.left(i), slice.right(i))
        } else {
          (slice.right(i), slice.left(i))
        }
        if own != 0.0 {
          heard[if is_left { 0 } else { 1 }] += 1
        }
        if other.abs() > 1.0e-6 {
          misplaced += 1
        }
      }
    }),
  )
  assert_true(heard[0] > 0 && heard[1] > 0)
  // Slots changed hands while every note was still releasing.
  assert_true(started > sounding.length())
  assert_eq(misplaced, 0)
}

///|
test "observed voices carry the sends and the part that started them, through the tail" {
  let source =
    #|song(bpm(480),
    #|  section("a", 1/4, note("C4").s("pad").release(1).room(0.9).delay(0.8)),
    #|  section("b", 1/4, s("bd")),
    #|  part("p", "a"), part("q", "b"))
  let end = 12000
  let mut tail = 0
  let mut in_next_part = 0
  let mut wrong = 0
  ignore(
    played_observed(source, 150, (start, onset, slice) => {
      if onset.part_index() == Some(0) {
        if slice.reverb_send != 0.9 || slice.delay_send != 0.8 {
          wrong += 1
        }
        for i in 0..<slice.frames {
          if start + i >= end / 2 && start + i < end {
            in_next_part += 1
          }
        }
        if start >= end + 128 {
          tail += slice.frames
        }
      } else if slice.reverb_send != 0.0 || slice.delay_send != 0.0 {
        wrong += 1
      }
      if onset.repetition() != 1L {
        wrong += 1
      }
    }),
  )
  assert_eq(wrong, 0)
  assert_eq(in_next_part, end / 2)
  assert_true(tail > 0)
}

///|
test "a voice is observed before its instrument's shared body" {
  let sounds = @presets.standard().add_instrument(
    "shared_plate",
    shared_delay_plate(voices=1),
  )
  let blocks = 200
  let voices = FixedArray::make(blocks * 128, 0.0)
  let output = played_observed(
    "song(bpm(120), section(\"a\", 1/8, note(\"C4\").s(\"shared_plate\")), part(\"p\", \"a\"))",
    blocks,
    sounds~,
    (start, _, slice) => {
      for i in 0..<slice.frames {
        voices[start + i] += slice.left(i).to_double()
      }
    },
  )
  // The plate rings on after the voice is quiet.
  let mut quiet_from = 0
  for i, sample in voices {
    if sample.abs() > 1.0e-6 {
      quiet_from = i + 1
    }
  }
  assert_true(quiet_from > 0)
  assert_true(output[quiet_from:].iter().any(frame => frame.0.abs() > 1.0e-4))
}

///|
test "an observed voice's onset describes its own playback without an onset observer" {
  let gains : Set[Double] = Set([])
  let durations : Set[Int64] = Set([])
  ignore(
    played_observed(
      "bpm(240); note(\"C4*4\").gain(\"0.2 0.4\").gate(0.5)",
      400,
      (_, onset, _) => {
        let playback = onset.playback()
        gains.insert(playback.gain.unwrap_or(-1.0))
        durations.insert(playback.duration_samples)
      },
    ),
  )
  assert_eq(gains.to_array()..sort(), [0.2, 0.4])
  assert_eq(durations.to_array(), [6000L])
}
