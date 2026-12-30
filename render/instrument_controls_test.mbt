///|
/// Host-defined struck plate instrument with:
/// - `hardness` (per-voice onset, ADR-0038 1 key -> 2 scaled targets)
/// - `damping` (shared post-voice body live control)
/// - `pickup` (shared post-voice body live control, stepped or smoothed)
fn struck_plate_patch(
  voices~ : Int32 = 4,
  smooth_pickup~ : Bool = false,
) -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  @sound_bank.VoicePatch::instrument(
    voices~,
    voice=(b, inst) => {
      let hardness = inst.onset("hardness", default=0.5)
      let freq = inst.pitch(default=220.0)
      let strike_env = b.adsr(
        gate=inst.gate(),
        attack=0.001,
        decay=0.18,
        sustain=0.0,
        release=0.12,
      )
      let overtone_env = b.adsr(
        gate=inst.gate(),
        attack=0.001,
        decay=0.06,
        sustain=0.0,
        release=0.03,
      )
      // ADR-0038: one control (`hardness`) drives two differently scaled targets,
      // both inheriting its declared `default=0.5` automatically.
      let fund = b.sine(freq)
      let overtone = b.sine(freq * b.constant(2.756)) *
        overtone_env *
        hardness.signal(scale=0.6)
      (fund + overtone)
      .lowpass(cutoff_hz=hardness.bind(scale=4800.0), q=1.2)
      .shaped_by(strike_env, level=0.7)
    },
    body=(b, body) => {
      let damping = body.live("damping", default=0.3)
      let pickup = body.live("pickup", default=0.5)
      let shaped = b
        .stereo_input()
        .lowpass(cutoff_hz=damping.bind(scale=4000.0), q=0.9)
      let pickup_raw = pickup.range(low=0.2, high=1.0)
      let pickup_env = if smooth_pickup {
        pickup_raw.lowpass(cutoff_hz=25.0, q=0.707)
      } else {
        pickup_raw
      }
      shaped.shaped_by(pickup_env, level=1.0)
    },
  )
}

///|
/// Second host instrument sharing the same control names (`hardness`, `damping`)
/// at different internal parameter indices to verify zero collision.
fn struck_bell_patch() -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  @sound_bank.VoicePatch::instrument(
    voices=4,
    voice=(b, inst) => {
      let shimmer = inst.onset("shimmer", default=0.2)
      let hardness = inst.onset("hardness", default=0.4)
      let freq = b.param(Note, default=440.0, unit=MidiToHz)
      let env = b.adsr(
        gate=b.gate(Gate),
        attack=0.001,
        decay=0.15,
        sustain=0.0,
        release=0.1,
      )
      let sig = b.sine(freq) +
        b.sine(freq * b.constant(2.0)) * shimmer.signal(scale=0.5) +
        b.sine(freq * b.constant(3.01)) * hardness.signal(scale=0.5)
      sig.shaped_by(env, level=0.6)
    },
    body=(b, body) => {
      let damping = body.live("damping", default=0.2)
      b.stereo_input().shaped_by(damping.range(low=1.0, high=0.3), level=1.0)
    },
  )
}

///|
test "#650 check 1: per-voice onset hardness (ADR-0038 2 targets) via Mini .param" {
  let sounds = @presets.standard().add_instrument("plate", struck_plate_patch())
  let catalog = sounds.catalog()

  let soft_player = @render.player(sounds~)
  let hard_player = @render.player(sounds~)
  let seq_player = @render.player(sounds~)

  soft_player
  .compile(
    @mini.PlaybackInput::text(
      "bpm(120);note(\"C4\").s(\"plate\").param(\"hardness\", 0.1)",
      catalog~,
    ).to_song(),
  )
  .start()
  hard_player
  .compile(
    @mini.PlaybackInput::text(
      "bpm(120);note(\"C4\").s(\"plate\").param(\"hardness\", 0.95)",
      catalog~,
    ).to_song(),
  )
  .start()
  seq_player
  .compile(
    @mini.PlaybackInput::text(
      "bpm(120);note(\"C4 C4\").s(\"plate\").param(\"hardness\", \"0.1 0.95\")",
      catalog~,
    ).to_song(),
  )
  .start()

  let soft_audio = @render.capture(soft_player, Frames(4096L))
  let hard_audio = @render.capture(hard_player, Frames(4096L))
  let seq_audio = @render.capture(seq_player, Frames(48000L))

  assert_true(audio_peak(soft_audio) > 0.05)
  assert_true(audio_peak(hard_audio) > 0.05)
  assert_true(audio_max_diff(soft_audio, hard_audio) > 0.05)
  assert_true(audio_peak(seq_audio) > 0.05)
}

///|
test "#650 check 2: shared post-voice body live damping + Mini driving same declaration" {
  let sounds = @presets.standard().add_instrument("plate", struck_plate_patch())
  let catalog = sounds.catalog()

  let p_open = @render.player(sounds~)
  let p_damped = @render.player(sounds~)
  let damping_open = p_open.control(instrument="plate", name="damping")
  let damping_live = p_damped.control(instrument="plate", name="damping")

  let score = "bpm(120);note(\"C4\").s(\"plate\").param(\"hardness\", 0.9)"
  p_open.compile(@mini.PlaybackInput::text(score, catalog~).to_song()).start()
  p_damped.compile(@mini.PlaybackInput::text(score, catalog~).to_song()).start()

  assert_eq(p_open.set_control(damping_open, 0.95), Applied)
  assert_eq(p_damped.set_control(damping_live, 0.95), Applied)

  // First 1024 frames are identical before live tweak.
  let head_a = @render.capture(p_open, Frames(1024))
  let head_b = @render.capture(p_damped, Frames(1024))
  assert_eq(audio_max_diff(head_a, head_b), 0.0)

  // Now damp mid-tail on p_damped only.
  assert_eq(p_damped.set_control(damping_live, 0.05), Applied)
  let tail_open = @render.capture(p_open, Frames(4096))
  let tail_damped = @render.capture(p_damped, Frames(4096))
  assert_true(audio_max_diff(tail_open, tail_damped) > 0.01)

  // Mini `.param("damping", ...)` drives the exact same SharedLive control.
  let p_mini_open = @render.player(sounds~)
  let p_mini_damped = @render.player(sounds~)
  p_mini_open
  .compile(
    @mini.PlaybackInput::text(
      "bpm(120);note(\"C4\").s(\"plate\").param(\"hardness\", 0.9).param(\"damping\", 0.95)",
      catalog~,
    ).to_song(),
  )
  .start()
  p_mini_damped
  .compile(
    @mini.PlaybackInput::text(
      "bpm(120);note(\"C4\").s(\"plate\").param(\"hardness\", 0.9).param(\"damping\", 0.05)",
      catalog~,
    ).to_song(),
  )
  .start()
  let a1 = @render.capture(p_mini_open, Frames(4096L))
  let a2 = @render.capture(p_mini_damped, Frames(4096L))
  assert_true(audio_max_diff(a1, a2) > 0.01)
}

///|
test "#650 check 3: pickup stepped vs smoothed on shared body from same declaration" {
  let stepped_sounds = @presets.standard().add_instrument(
    "plate",
    struck_plate_patch(smooth_pickup=false),
  )
  let smooth_sounds = @presets.standard().add_instrument(
    "plate",
    struck_plate_patch(smooth_pickup=true),
  )

  let p_step = @render.player(sounds=stepped_sounds)
  let p_smooth = @render.player(sounds=smooth_sounds)
  let h_step = p_step.control(instrument="plate", name="pickup")
  let h_smooth = p_smooth.control(instrument="plate", name="pickup")
  assert_eq(p_step.set_control(h_step, 0.0), Applied)
  assert_eq(p_smooth.set_control(h_smooth, 0.0), Applied)

  let score = "bpm(120);note(\"C4\").s(\"plate\").param(\"hardness\", 0.8)"
  p_step
  .compile(
    @mini.PlaybackInput::text(score, catalog=stepped_sounds.catalog()).to_song(),
  )
  .start()
  p_smooth
  .compile(
    @mini.PlaybackInput::text(score, catalog=smooth_sounds.catalog()).to_song(),
  )
  .start()

  let audio_step = @render.replay(p_step, Frames(1024), events=[
    { frame: 256, handle: h_step, value: 1.0, },
  ])
  let audio_smooth = @render.replay(p_smooth, Frames(1024), events=[
    { frame: 256, handle: h_smooth, value: 1.0, },
  ])
  assert_true(audio_max_diff(audio_step, audio_smooth) > 0.01)
}

///|
test "#650 check 4: same-name controls on two instruments without collision" {
  let sounds = @presets.standard()
    .add_instrument("plate", struck_plate_patch())
    .add_instrument("chime", struck_bell_patch())
  let catalog = sounds.catalog()

  // `hardness` is OnsetParam(0) on plate and OnsetParam(1) on chime.
  let p = @render.player(sounds~)
  let score =
    #|bpm(120);
    #|stack(
    #|  note("C4").s("plate").param("hardness", 0.9),
    #|  note("G4").s("chime").param("hardness", 0.2).param("shimmer", 0.8)
    #|)
  p.compile(@mini.PlaybackInput::text(score, catalog~).to_song()).start()

  let plate_damping = p.control(instrument="plate", name="damping")
  let bell_damping = p.control(instrument="chime", name="damping")
  assert_eq(p.set_control(plate_damping, 0.9), Applied)
  assert_eq(p.set_control(bell_damping, 0.1), Applied)
  let out = @render.capture(p, Frames(2048))
  assert_true(audio_peak(out) > 0.05)
}

///|
test "#650 check 5: compile diagnostics, lookup errors, foreign handles, atomic batch" {
  let sounds = @presets.standard().add_instrument("plate", struck_plate_patch())
  let catalog = sounds.catalog()

  // 1. Unknown control names the selected instrument and points at the control name.
  let unknown_input = @mini.PlaybackInput::text(
    "note(\"C4\").s(\"plate\").param(\"mystery\", 0.5)",
    catalog~,
  )
  let unknown_msg = try {
    ignore(unknown_input.compile_program())
    ""
  } catch {
    err => "\{err}"
  }
  assert_true(unknown_msg.contains("plate"))
  assert_true(unknown_msg.contains("mystery"))

  // 2. Out-of-range literal and pattern rejected at compile time.
  let oor_literal = @mini.PlaybackInput::text(
    "note(\"C4\").s(\"plate\").param(\"hardness\", 1.5)",
    catalog~,
  )
  let oor_lit_msg = try {
    ignore(oor_literal.compile_program())
    ""
  } catch {
    err => "\{err}"
  }
  assert_true(oor_lit_msg.contains("hardness"))
  assert_true(oor_lit_msg.contains("plate"))

  let oor_pattern = @mini.PlaybackInput::text(
    "note(\"C4 E4\").s(\"plate\").param(\"hardness\", \"0.2 1.5\")",
    catalog~,
  )
  let oor_pat_failed = try {
    ignore(oor_pattern.compile_program())
    false
  } catch {
    _ => true
  }
  assert_true(oor_pat_failed)

  // 3. Lookup errors: NotLiveControl, UnknownControl, UnknownInstrumentName.
  let p1 = @render.player(sounds~)
  let p2 = @render.player(sounds~)
  let not_live = try {
    ignore(p1.control(instrument="plate", name="hardness"))
    false
  } catch {
    @player.NotLiveControl(_, name) => name == "hardness"
    _ => false
  }
  assert_true(not_live)

  let unknown_ctrl = try {
    ignore(p1.control(instrument="plate", name="nope"))
    false
  } catch {
    @player.UnknownControl(_, name) => name == "nope"
    _ => false
  }
  assert_true(unknown_ctrl)

  let unknown_inst = try {
    ignore(p1.control(instrument="missing_inst", name="damping"))
    false
  } catch {
    @player.UnknownInstrument(name) => name == "missing_inst"
    _ => false
  }
  assert_true(unknown_inst)

  // 4. Foreign player handle rejected without mutating state.
  let h1_damp = p1.control(instrument="plate", name="damping")
  let h1_pick = p1.control(instrument="plate", name="pickup")
  let h2_damp = p2.control(instrument="plate", name="damping")
  assert_eq(p1.set_control(h2_damp, 0.5), UnknownHandle)
  assert_eq(p1.set_control(h1_damp, 2.0), InvalidParamValue)

  // 5. Atomic batch: valid + invalid leaves the first control completely untouched.
  let p_ref = @render.player(sounds~)
  let score = "bpm(120);note(\"C4\").s(\"plate\").param(\"hardness\", 0.8)"
  p1.compile(@mini.PlaybackInput::text(score, catalog~).to_song()).start()
  p_ref.compile(@mini.PlaybackInput::text(score, catalog~).to_song()).start()

  let batch = @player.InstrumentControlBatch(capacity=4)
  batch[h1_damp] = 0.95
  batch[h1_pick] = 9.9 // out of range -> entire batch must be rejected!
  assert_eq(p1.apply_controls(batch), InvalidParamValue)

  let a = @render.capture(p1, Frames(1024))
  let b = @render.capture(p_ref, Frames(1024))
  assert_eq(audio_max_diff(a, b), 0.0)

  // 6. Batch subscript assignment upserts duplicate handles in place without consuming capacity.
  let upsert_batch = @player.InstrumentControlBatch(capacity=1)
  upsert_batch[h1_damp] = 0.1
  upsert_batch[h1_damp] = 0.9
  assert_eq(upsert_batch.length(), 1)
  assert_true(!upsert_batch.is_overflowed())
  assert_eq(p1.apply_controls(upsert_batch), Applied)
}

///|
test "#650 check 6: ORBIT 3 exact-frame replay (0, 49, 50, 127, 128) is block-size invariant" {
  let sounds = @presets.standard().add_instrument("plate", struck_plate_patch())
  let catalog = sounds.catalog()
  let score = "bpm(120);note(\"C4\").s(\"plate\").param(\"hardness\", 0.9)"

  fn run_with_block_size(
    block_size : Int32,
    schedule : Array[(Int32, String, Double)],
  ) -> @render.Audio raise {
    let ctx = @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size~,
    )
    let p = @player.Player(ctx, sounds)
    let damping = p.control(instrument="plate", name="damping")
    let pickup = p.control(instrument="plate", name="pickup")
    let events : Array[@render.ControlEvent] = schedule.map(ev => {
      let handle = if ev.1 == "damping" { damping } else { pickup }
      { frame: ev.0, handle, value: ev.2, }
    })
    p.compile(@mini.PlaybackInput::text(score, catalog~).to_song()).start()
    @render.replay(p, Frames(512), events=events[:])
  }

  let exact_schedule : Array[(Int32, String, Double)] = [
    (0, "pickup", 0.2),
    (49, "pickup", 0.9),
    (50, "damping", 0.85),
    (127, "pickup", 0.1),
    (128, "damping", 0.15),
  ]

  let audio_1 = run_with_block_size(1, exact_schedule)
  let audio_64 = run_with_block_size(64, exact_schedule)
  let audio_128 = run_with_block_size(128, exact_schedule)

  assert_true(audio_peak(audio_128) > 0.05)
  assert_eq(audio_max_diff(audio_1, audio_64), 0.0)
  assert_eq(audio_max_diff(audio_64, audio_128), 0.0)

  // Offset 49 vs offset 50 must produce distinct output.
  let shifted_schedule : Array[(Int32, String, Double)] = [
    (0, "pickup", 0.2),
    (50, "pickup", 0.9),
    (50, "damping", 0.85),
    (127, "pickup", 0.1),
    (128, "damping", 0.15),
  ]
  let audio_shifted = run_with_block_size(128, shifted_schedule)
  assert_true(audio_max_diff(audio_128, audio_shifted) > 0.001)

  // Negative control: rounding events to 128-frame block boundaries differs.
  let quantized_schedule : Array[(Int32, String, Double)] = [
    (0, "pickup", 0.2),
    (0, "pickup", 0.9),
    (0, "damping", 0.85),
    (128, "pickup", 0.1),
    (128, "damping", 0.15),
  ]
  let audio_quantized = run_with_block_size(128, quantized_schedule)
  assert_true(audio_max_diff(audio_128, audio_quantized) > 0.001)
}

///|
test "#650 check 7: stack().param() distributes across different local param indices and >4 onset controls work" {
  let sounds = @presets.standard()
    .add_instrument("plate", struck_plate_patch())
    .add_instrument("chime", struck_bell_patch())
  let catalog = sounds.catalog()

  // `hardness` is OnsetParam(0) on plate and OnsetParam(1) on chime;
  // applying `.param("hardness", ...)` on `stack(...)` distributes cleanly.
  let p = @render.player(sounds~)
  let score =
    #|bpm(120);
    #|stack(
    #|  note("C4").s("plate"),
    #|  note("G4").s("chime")
    #|).param("hardness", "0.2 0.9")
  p.compile(@mini.PlaybackInput::text(score, catalog~).to_song()).start()
  let out = @render.capture(p, Frames(2048))
  assert_true(audio_peak(out) > 0.05)

  // More than 4 onset controls on one instrument works with no artificial 4-slot cap.
  let many = @sound_bank.VoicePatch::instrument(voices=2, voice=(b, inst) => {
    let p0 = inst.onset("p0", default=0.5)
    let p1 = inst.onset("p1", default=0.5)
    let p2 = inst.onset("p2", default=0.5)
    let p3 = inst.onset("p3", default=0.5)
    let p4 = inst.onset("p4", default=0.5)
    let p5 = inst.onset("p5", default=0.5)
    let freq = b.param(Note, default=220.0, unit=MidiToHz)
    let env = b.adsr(
      gate=b.gate(Gate),
      attack=0.001,
      decay=0.1,
      sustain=0.0,
      release=0.05,
    )
    let mix = p0.signal(scale=0.2) +
      p1.signal(scale=0.2) +
      p2.signal(scale=0.2) +
      p3.signal(scale=0.2) +
      p4.signal(scale=0.2) +
      p5.signal(scale=0.2)
    (b.sine(freq) * mix).shaped_by(env, level=0.5)
  })
  assert_eq(many.controls().length(), 6)

  // Duplicate control name across voice and body fails fast with InvalidControl.
  let dup_failed = try {
    ignore(
      @sound_bank.VoicePatch::instrument(
        voices=2,
        voice=(b, inst) => {
          let h = inst.onset("hardness", default=0.5)
          let env = b.adsr(
            gate=b.gate(Gate),
            attack=0.001,
            decay=0.1,
            sustain=0.0,
            release=0.05,
          )
          (b.sine(b.param(Note, default=220.0, unit=MidiToHz)) * h.signal()).shaped_by(
            env,
            level=0.5,
          )
        },
        body=(b, body) => {
          let _ = body.live("hardness", default=0.5)
          b.stereo_input()
        },
      ),
    )
    false
  } catch {
    @sound_bank.VoicePatchError::InvalidControl(
      @palette.DuplicateControlName(name),
    ) => name == "hardness"
    _ => false
  }
  assert_true(dup_failed)
}

///|
test "#650 check 8: follow_control continuous signal, own triangle, UnboundControl, EventOutOfRange" {
  // 1. VoiceFollow continuously modulates a sounding voice via Mini signal.
  let bowed_patch = @sound_bank.VoicePatch::instrument(voices=2, voice=(b, inst) => {
    let pressure = inst.follow("pressure", default=0.5)
    let freq = b.param(Note, default=220.0, unit=MidiToHz)
    let env = b.adsr(
      gate=b.gate(Gate),
      attack=0.002,
      decay=0.01,
      sustain=1.0,
      release=0.05,
    )
    (b.sine(freq) * pressure.range(low=0.1, high=1.0)).shaped_by(env, level=0.7)
  })
  let bowed_sounds = @presets.standard().add_instrument("bowed", bowed_patch)
  let bowed_catalog = bowed_sounds.catalog()

  let p_const = @render.player(sounds=bowed_sounds)
  let p_sweep = @render.player(sounds=bowed_sounds)
  p_const
  .compile(
    @mini.PlaybackInput::text(
      "bpm(120);note(\"C4\").s(\"bowed\").param(\"pressure\", 0.5)",
      catalog=bowed_catalog,
    ).to_song(),
  )
  .start()
  p_sweep
  .compile(
    @mini.PlaybackInput::text(
      "bpm(120);note(\"C4\").s(\"bowed\").param(\"pressure\", sine.range(0.05, 1.0))",
      catalog=bowed_catalog,
    ).to_song(),
  )
  .start()
  let audio_const = @render.capture(p_const, Frames(24000L))
  let audio_sweep = @render.capture(p_sweep, Frames(24000L))
  assert_true(audio_peak(audio_const) > 0.05)
  assert_true(audio_peak(audio_sweep) > 0.05)
  assert_true(audio_max_diff(audio_const, audio_sweep) > 0.05)

  // 2. An instrument with a built-in name brings its own controls.
  let replaced_sounds = @presets.standard().add_instrument(
    "triangle",
    struck_plate_patch(),
  )
  let replaced_player = @render.player(sounds=replaced_sounds)
  let tri_damping = replaced_player.control(
    instrument="triangle",
    name="damping",
  )
  assert_eq(replaced_player.set_control(tri_damping, 0.8), Applied)
  replaced_player
  .compile(
    @mini.PlaybackInput::text(
      "bpm(120);note(\"C4\").s(\"triangle\").param(\"hardness\", 0.85)",
      catalog=replaced_sounds.catalog(),
    ).to_song(),
  )
  .start()
  let replaced_audio = @render.replay(replaced_player, Frames(2048), events=[
    { frame: 512, handle: tri_damping, value: 0.1, },
  ])
  assert_true(audio_peak(replaced_audio) > 0.05)

  // 3. Unbound declared control fails fast in VoicePatch::instrument.
  let unbound_voice_failed = try {
    ignore(
      @sound_bank.VoicePatch::instrument(voices=2, voice=(b, inst) => {
        let _ = inst.onset("unused", default=0.5)
        let env = b.adsr(
          gate=b.gate(Gate),
          attack=0.001,
          decay=0.1,
          sustain=0.0,
          release=0.05,
        )
        b
        .sine(b.param(Note, default=220.0, unit=MidiToHz))
        .shaped_by(env, level=0.5)
      }),
    )
    false
  } catch {
    @sound_bank.VoicePatchError::UnboundControl(name) => name == "unused"
    _ => false
  }
  assert_true(unbound_voice_failed)

  let unbound_body_failed = try {
    ignore(
      @sound_bank.VoicePatch::instrument(
        voices=2,
        voice=(b, _inst) => {
          let env = b.adsr(
            gate=b.gate(Gate),
            attack=0.001,
            decay=0.1,
            sustain=0.0,
            release=0.05,
          )
          b
          .sine(b.param(Note, default=220.0, unit=MidiToHz))
          .shaped_by(env, level=0.5)
        },
        body=(b, body) => {
          let _ = body.live("orphan", default=0.5)
          b.stereo_input()
        },
      ),
    )
    false
  } catch {
    @sound_bank.VoicePatchError::UnboundControl(name) => name == "orphan"
    _ => false
  }
  assert_true(unbound_body_failed)

  // 4. capture_with_controls rejects events at or beyond the capture window.
  let oor_event_failed = try {
    ignore(
      @render.replay(replaced_player, Frames(256), events=[
        { frame: 256, handle: tri_damping, value: 0.5, },
      ]),
    )
    false
  } catch {
    @render.EventOutOfRange(0, 256, 256) => true
    _ => false
  }
  assert_true(oor_event_failed)
}

///|
test "replay honors Length contract including zero frames and cursor commit" {
  // 137 BPM at 48 kHz produces a non-integer frames-per-cycle so cursor credit matters.
  let source = "bpm(137); note(\"C4 E4 G4 C5\")"
  let p_replay = @render.player(sample_rate=48000, block_size=128)
  let p_capture = @render.player(sample_rate=48000, block_size=128)
  p_replay
  .compile(
    @mini.PlaybackInput::text(source, catalog=p_replay.catalog()).to_song(),
  )
  .start()
  p_capture
  .compile(
    @mini.PlaybackInput::text(source, catalog=p_capture.catalog()).to_song(),
  )
  .start()

  let empty = @render.replay(p_replay, Frames(0), events=[])
  assert_eq(empty.frames(), 0)

  let negative_rejected = try {
    ignore(@render.replay(p_replay, Frames(-1), events=[]))
    false
  } catch {
    @render.ReplayError::Capture(InvalidLength(Frames(-1))) => true
    _ => false
  }
  assert_true(negative_rejected)

  let a1 = @render.replay(p_replay, Cycles(1), events=[])
  let a2 = @render.capture(p_replay, Cycles(1))
  let b1 = @render.capture(p_capture, Cycles(1))
  let b2 = @render.capture(p_capture, Cycles(1))
  assert_eq(a1.frames(), b1.frames())
  assert_eq(a2.frames(), b2.frames())
  assert_eq(a1.samples, b1.samples)
  assert_eq(a2.samples, b2.samples)
}

///|
/// A tone whose level and moving cutoff are declared under the given names.
fn declared_tone_patch(
  level_name : String,
  cutoff_name : String,
) -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  @sound_bank.VoicePatch::instrument(voices=4, voice=(b, inst) => {
    let level = inst.onset(level_name, default=0.5)
    let cutoff = inst.follow(cutoff_name, min=100.0, max=8000.0, default=2000.0)
    (b.saw(inst.pitch()) * level.signal())
    .lowpass(cutoff_hz=cutoff.bind())
    .shaped_by(b.adsr(gate=inst.gate(), release=0.5))
  })
}

///|
fn two_tones() -> @sound_bank.Sounds raise {
  @presets.standard()
  .add_instrument("first", declared_tone_patch("level", "cutoff"))
  .add_instrument("second", declared_tone_patch("loudness", "edge"))
}

///|
fn play_text(
  sounds : @sound_bank.Sounds,
  score : String,
  frames~ : Int64 = 48000L,
) -> @render.Audio raise {
  let player = @render.player(sounds~)
  player
  .compile(@mini.PlaybackInput::text(score, catalog=sounds.catalog()).to_song())
  .start()
  @render.capture(player, Frames(frames))
}

///|
fn assert_same_audio(
  sounds : @sound_bank.Sounds,
  score : String,
  expected : String,
) -> Unit raise {
  let audio = play_text(sounds, score)
  assert_true(audio_peak(audio) > 0.01)
  assert_eq(audio_max_diff(audio, play_text(sounds, expected)), 0.0)
}

///|
test "a control reaches only the instrument it was written for" {
  let sounds = two_tones()
  // `level` and `loudness` are both the first onset control of their patch,
  // `cutoff` and `edge` both the first moving one.
  assert_same_audio(
    sounds, "note(\"C4\").s(\"first\").param(\"level\", 0.9).s(\"second\")", "note(\"C4\").s(\"second\")",
  )
  assert_same_audio(
    sounds, "note(\"C4\").s(\"first\").param(\"cutoff\", sine.range(200, 8000)).s(\"second\")",
    "note(\"C4\").s(\"second\")",
  )
  // Drums and samples declare no controls.
  assert_same_audio(
    sounds, "let both = stack(note(\"C4\").s(\"first\"), s(\"bd\")); both.param(\"level\", 0.9)",
    "stack(note(\"C4\").s(\"first\").param(\"level\", 0.9), s(\"bd\"))",
  )
  // The value stays with its own notes when the other instrument plays some.
  assert_same_audio(
    sounds, "note(\"C4 E4\").s(\"first\").param(\"level\", 0.9).s(\"~ second\")",
    "stack(note(\"C4 ~\").s(\"first\").param(\"level\", 0.9), note(\"~ E4\").s(\"second\"))",
  )
}

///|
test "an instrument that uses a control key without declaring it takes no value" {
  let undeclared = @sound_bank.VoicePatch::build(voices=4, b => {
    b.sine(b.param(Note, default=440.0, unit=MidiToHz)) *
    b.param(OnsetParam(0), default=0.25) *
    b.adsr(gate=b.gate(Gate))
  })
  assert_same_audio(
    two_tones().add_instrument("raw", undeclared),
    "note(\"C4\").s(\"first\").param(\"level\", 0.9).s(\"raw\")",
    "note(\"C4\").s(\"raw\")",
  )
}

///|
test "one param sets a control of the same name on every instrument" {
  let sounds = @presets.standard()
    .add_instrument("plate", struck_plate_patch())
    .add_instrument("chime", struck_bell_patch())
  // `hardness` is numbered 0 on plate and 1 on chime.
  assert_same_audio(
    sounds, "note(\"C4 E4\").s(\"plate chime\").param(\"hardness\", 0.9)", "stack(note(\"C4 ~\").s(\"plate\").param(\"hardness\", 0.9), note(\"~ E4\").s(\"chime\").param(\"hardness\", 0.9))",
  )
  // Notes the last `.s` leaves alone keep their instrument and take the value.
  assert_same_audio(
    sounds, "note(\"C4 E4\").s(\"plate\").s(\"~ chime\").param(\"hardness\", 0.9)",
    "note(\"C4 E4\").s(\"plate chime\").param(\"hardness\", 0.9)",
  )
}

///|
test "naming a stack keeps the events that drop after a param" {
  let layers = "stack(note(\"c4*8\").s(\"first\"), note(\"e4*8\").s(\"first\"), s(\"bd*8\"))"
  assert_same_audio(
    two_tones(),
    "\{layers}.param(\"level\", 0.9).degradeBy(0.5)",
    "let a = \{layers}; a.param(\"level\", 0.9).degradeBy(0.5)",
  )
}

///|
test "an instrument with a built-in name keeps its controls to itself" {
  let replaced = two_tones().add_instrument(
    "pluck",
    declared_tone_patch("force", "edge"),
  )
  assert_same_audio(
    replaced, "note(\"C4\").s(\"first\").param(\"level\", 0.9).s(\"pluck\")", "note(\"C4\").s(\"pluck\")",
  )
  let plain = play_text(replaced, "note(\"C4\").s(\"pluck\")")
  let forced = play_text(
    replaced, "note(\"C4\").s(\"pluck\").param(\"force\", 0.9)",
  )
  assert_true(audio_max_diff(plain, forced) > 0.01)
}

///|
test "an earlier instrument that cannot take the value does not refuse the score" {
  let narrow = @sound_bank.VoicePatch::instrument(voices=4, voice=(b, inst) => {
    let level = inst.onset("level", max=0.5, default=0.25)
    b.sine(inst.pitch()) * level.signal() * b.adsr(gate=inst.gate())
  })
  assert_same_audio(
    two_tones().add_instrument("narrow", narrow),
    "note(\"C4\").s(\"narrow\").s(\"first\").param(\"level\", 0.9)",
    "note(\"C4\").s(\"first\").param(\"level\", 0.9)",
  )
}

///|
test "a param reaches only instruments that can play where it is written" {
  let sounds = two_tones().add_instrument(
    "third",
    declared_tone_patch("level", "cutoff"),
  )
  // `third` covers every note, so `first` plays none when `level` is set.
  assert_same_audio(
    sounds, "note(\"C4\").s(\"first\").s(\"third\").param(\"level\", 0.9).s(\"first\")",
    "note(\"C4\").s(\"first\")",
  )
  // An `.s` that chooses nothing leaves every note as it was.
  assert_same_audio(
    sounds, "note(\"C4\").s(\"first\").s(\"~\").param(\"level\", 0.9)", "note(\"C4\").s(\"first\").param(\"level\", 0.9)",
  )
}

///|
test "a param reaches the default instrument where .s leaves it" {
  let sounds = two_tones().add_instrument(
    "triangle",
    declared_tone_patch("level", "cutoff"),
  )
  assert_same_audio(
    sounds, "note(\"C4 E4\").s(\"~ first\").param(\"level\", 0.9)", "note(\"C4 E4\").s(\"triangle first\").param(\"level\", 0.9)",
  )
}

///|
test "a drum whose patch declares a control takes a value of its own" {
  let tones = two_tones()
  let patch = tones.instrument(tones.catalog().find("first").unwrap())
  let sounds = @sound_bank.Sounds(sampler=() => @presets.standard().sampler(), instrument=_ =>
    patch).add_instrument("first", patch)
  assert_same_audio(
    sounds, "let both = stack(note(\"C4\").s(\"first\"), s(\"bd\")); both.param(\"level\", 0.9)",
    "stack(note(\"C4\").s(\"first\").param(\"level\", 0.9), s(\"bd\").param(\"level\", 0.9))",
  )
  assert_same_audio(
    sounds, "stack(note(\"C4\").s(\"first\").param(\"level\", 0.9), s(\"bd\")).gain(1)",
    "note(\"C4\").s(\"first\").param(\"level\", 0.9) + s(\"bd\")",
  )
}

///|
test "a sampler patch binding an instrument-local control is refused" {
  let patch = declared_tone_patch("level", "cutoff")
  let result : Result[@sound_bank.Sounds, @sound_bank.SoundsError] = Ok(
    @sound_bank.Sounds(sampler=() => patch, instrument=_ => patch),
  ) catch {
    error => Err(error)
  }
  assert_true(result is Err(SamplerInstrumentControl(OnsetParam(0))))
}

///|
/// A sine whose envelope a score can change.
fn shaped_tone() -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  @sound_bank.VoicePatch::build(voices=4, b => {
    b.sine(b.param(Note, default=440.0, unit=MidiToHz)) *
    b.shape(
      gate=b.gate(Gate),
      attack=b.bind(Attack, default=0.0),
      hold=b.bind(Hold, default=@moondsp.FOREVER),
      decay=b.bind(Decay, default=@moondsp.FOREVER),
      sustain=b.bind(Sustain, default=1.0),
      release=b.bind(Release, default=0.01),
      ends_with_note=true,
    )
  })
}

///|
test "a control called hold is no shape by itself" {
  let patch = @sound_bank.VoicePatch::build(voices=2, b => {
    b.sine(440.0) *
    b.param(Hold, default=1.0) *
    b.adsr(
      gate=b.gate(Gate),
      attack=b.bind(Attack, default=0.0),
      sustain=1.0,
      release=0.01,
    )
  })
  let sounds = @presets.standard().add_instrument("host", patch)
  let play = more => play_text(sounds, "bpm(480); s(\"host\")\{more}")
  let steady = play(".hold(1)")
  // It sets the level, which the note keeps, and lets a note without a length sound.
  assert_true(audio_max_diff(play(".hold(0)"), steady) > 0.3)
  assert_eq(audio_max_diff(play(".hold(\"1 0\")"), steady), 0.0)
  assert_eq(audio_max_diff(play(".hold(1).gate(0)"), steady), 0.0)
}

///|
test "a score plays on a player whose sound takes less of an envelope" {
  let bank = patch => @presets.standard().add_instrument("host", patch)
  let whole = bank(shaped_tone())
  let parts = bank(
    @sound_bank.VoicePatch::build(voices=4, b => {
      b.sine(b.param(Note, default=440.0, unit=MidiToHz)) *
      b.adsr(gate=b.gate(Gate), attack=b.bind(Attack, default=0.0))
    }),
  )
  for each in [(whole, parts), (parts, whole)] {
    let (reader, sounds) = each
    let score = @mini.PlaybackInput::text(
      "s(\"host\").attack(0.1).decay(0.1)",
      catalog=reader.catalog(),
    )
    ignore(@render.player(sounds~).compile(score.to_song()))
  }
}

///|
test "a struck note of a sound that is held falls to 0 without a hold in its envelope too" {
  let patch = @sound_bank.VoicePatch::build(voices=4, b => {
    b.sine(b.param(Note, default=440.0, unit=MidiToHz)) *
    b.adsr(
      gate=b.gate(Gate),
      attack=b.bind(Attack, default=0.0),
      decay=b.bind(Decay, default=0.0),
      sustain=b.bind(Sustain, default=1.0),
      release=b.bind(Release, default=0.01),
    )
  })
  let sounds = @presets.standard().add_instrument("held", patch)
  let play = more => play_text(sounds, "bpm(480); s(\"held\")\{more}")
  let struck = play(".decay(0.1).sustain(0)")
  assert_true(audio_max_diff(struck, play("")) > 0.15)
  assert_eq(audio_max_diff(play(".decay(0.1)"), struck), 0.0)
  assert_eq(audio_max_diff(play(".decay(\"0.1 ~\")"), struck), 0.0)
  assert_eq(audio_max_diff(play(".hold(1).decay(0.1)"), play(".hold(1)")), 0.0)
}

///|
test "#829: 128 follow controls never alias and 129th fails before audio processing" {
  // 1. Capacity (128): build an instrument with 128 continuously followed
  // controls, each contributing a distinct weight `(i + 1) / 200.0`.
  let bank128 = @sound_bank.VoicePatch::instrument(voices=2, voice=(b, inst) => {
    let freq = b.param(Note, default=220.0, unit=MidiToHz)
    let env = b.adsr(
      gate=b.gate(Gate),
      attack=0.002,
      decay=0.01,
      sustain=1.0,
      release=0.05,
    )
    let mut sum = inst
      .follow("f_0", min=0.0, max=1.0, default=0.0)
      .signal(scale=0.005)
    for i in 1..<128 {
      let scale = (i + 1).to_double() / 200.0
      sum = sum +
        inst.follow("f_\{i}", min=0.0, max=1.0, default=0.0).signal(scale~)
    }
    (b.sine(freq) * sum).shaped_by(env, level=1.0)
  })
  assert_eq(bank128.controls().length(), 128)
  let sounds = @presets.standard().add_instrument("bank128", bank128)
  let catalog = sounds.catalog()

  // The first and the last, and both sides of each boundary between the words of the set
  // of followed controls, where the parameters come after the 25 built-in controls.
  // Each slot has a strictly larger weight, so distinct peaks prove zero aliasing.
  let probe_indices = [0, 38, 39, 102, 103, 127]
  let mut prev_peak : Float = 0.0
  for idx in probe_indices {
    let p = @render.player(sounds~)
    let src = "bpm(120); note(\"A3\").s(\"bank128\").param(\"f_\{idx}\", 1.0)"
    p.compile(@mini.PlaybackInput::text(src, catalog~).to_song()).start()
    let out = @render.capture(p, Frames(1024))
    let peak = audio_peak(out)
    assert_true(peak > prev_peak + 0.0005F)
    prev_peak = peak
  }

  // Verify continuous per-block follow updates in each word of that set by comparing each sweeping signal against a static baseline at its initial value (0.1).
  // The first one weighs too little for that.
  for idx in [38, 39, 102, 103, 127] {
    let p_static = @render.player(sounds~)
    let p_sweep = @render.player(sounds~)
    p_static
    .compile(
      @mini.PlaybackInput::text(
        "bpm(240); note(\"A3\").s(\"bank128\").param(\"f_\{idx}\", 0.1)",
        catalog~,
      ).to_song(),
    )
    .start()
    p_sweep
    .compile(
      @mini.PlaybackInput::text(
        "bpm(240); note(\"A3\").s(\"bank128\").param(\"f_\{idx}\", saw.range(0.1, 1.0))",
        catalog~,
      ).to_song(),
    )
    .start()
    let out_static = @render.capture(p_static, Frames(16384))
    let out_sweep = @render.capture(p_sweep, Frames(16384))
    assert_true(audio_max_diff(out_sweep, out_static) > 0.01)
  }

  // 2. One above capacity (129): fails fast with a diagnostic before audio processing.
  let overflow_rejected = try {
    ignore(
      @sound_bank.VoicePatch::instrument(voices=2, voice=(b, inst) => {
        let freq = b.param(Note, default=220.0, unit=MidiToHz)
        let mut sum = inst.follow("f_0").signal(scale=0.005)
        for i in 1..<129 {
          sum = sum + inst.follow("f_\{i}").signal(scale=0.005)
        }
        b.sine(freq) * sum
      }),
    )
    false
  } catch {
    @sound_bank.VoicePatchError::InvalidControl(
      @palette.TooManyFollowControls(128),
    ) => true
    _ => false
  }
  assert_true(overflow_rejected)
}

///|
test "#803 phase 3: 128 follow params plus onset param (>153 total schema slots) plays continuous follow without abort" {
  // 25 built-ins + 128 FollowParam + 1 OnsetParam = 154 schema slots, exceeding
  // the 153-slot default Controls buffer. FollowFeed must size its Controls
  // buffer to the instrument's full schema (`max_slots`), not the default.
  let mixed = @sound_bank.VoicePatch::instrument(voices=2, voice=(b, inst) => {
    let freq = b.param(Note, default=220.0, unit=MidiToHz)
    let env = b.adsr(
      gate=b.gate(Gate),
      attack=0.002,
      decay=0.01,
      sustain=1.0,
      release=0.05,
    )
    let amp = inst.onset("amp", min=0.0, max=1.0, default=0.5).signal()
    let mut sum = inst
      .follow("f_0", min=0.0, max=1.0, default=0.0)
      .signal(scale=0.5)
    for i in 1..<128 {
      sum = sum +
        inst.follow("f_\{i}", min=0.0, max=1.0, default=0.0).signal(scale=0.001)
    }
    (b.sine(freq) * sum * amp).shaped_by(env, level=1.0)
  })
  assert_eq(mixed.controls().length(), 129)
  let sounds = @presets.standard().add_instrument("mixed154", mixed)
  let catalog = sounds.catalog()
  let p_static = @render.player(sounds~)
  let p_sweep = @render.player(sounds~)
  p_static
  .compile(
    @mini.PlaybackInput::text(
      "bpm(240); note(\"A3\").s(\"mixed154\").param(\"amp\", 0.8).param(\"f_0\", 0.1)",
      catalog~,
    ).to_song(),
  )
  .start()
  p_sweep
  .compile(
    @mini.PlaybackInput::text(
      "bpm(240); note(\"A3\").s(\"mixed154\").param(\"amp\", 0.8).param(\"f_0\", saw.range(0.1, 1.0))",
      catalog~,
    ).to_song(),
  )
  .start()
  let out_static = @render.capture(p_static, Frames(16384))
  let out_sweep = @render.capture(p_sweep, Frames(16384))
  assert_true(audio_max_diff(out_sweep, out_static) > 0.01)
}

///|
test "#803 phase 1: held voice across LiveReplace with changed control order stays accurate without aliasing" {
  let morph = @sound_bank.VoicePatch::instrument(voices=4, voice=(b, inst) => {
    let a = inst.follow("a", min=0.0, max=1.0, default=0.0)
    let c_b = inst.follow("b", min=0.0, max=1.0, default=0.0)
    let c = inst.follow("c", min=0.0, max=1.0, default=0.0)
    let freq = b.param(Note, default=220.0, unit=MidiToHz)
    let env = b.adsr(
      gate=b.gate(Gate),
      attack=0.002,
      decay=0.01,
      sustain=1.0,
      release=1.5,
    )
    // Distinct weights so any aliasing or control swap alters the output.
    let amp = a.signal(scale=0.1) + c_b.signal(scale=0.3) + c.signal(scale=0.6)
    (b.sine(freq) * amp).shaped_by(env, level=1.0)
  })
  let sounds = @presets.standard().add_instrument("morph", morph)
  let catalog = sounds.catalog()

  // At bpm(240), 1 cycle = 1s (48,000 frames). After 2,048 frames the initial
  // A3 voice is held (release=1.5s), while the replaced `note("E4*4")` fires
  // new E4 voices every 12,000 frames during the 16,384-frame post window.
  let initial =
    #|bpm(240); note("A3").s("morph")
    #|  .param("a", saw.range(0.1, 0.9))
    #|  .param("b", 0.2)
    #|  .param("c", tri.range(0.2, 0.9))
  let initial_static =
    #|bpm(240); note("A3").s("morph")
    #|  .param("a", 0.1)
    #|  .param("b", 0.2)
    #|  .param("c", 0.2)
  let replaced_same_order =
    #|bpm(240); note("E4*4").s("morph")
    #|  .param("a", isaw.range(0.2, 0.8))
    #|  .param("b", saw.range(0.1, 0.9))
    #|  .param("c", 0.5)
  let replaced_reordered =
    #|bpm(240); note("E4*4").s("morph")
    #|  .param("c", 0.5)
    #|  .param("a", isaw.range(0.2, 0.8))
    #|  .param("b", saw.range(0.1, 0.9))

  let p_ref = @render.player(sounds~)
  let p_reordered = @render.player(sounds~)
  let p_static = @render.player(sounds~)
  let p_silence = @render.player(sounds~)
  p_ref.compile(@mini.PlaybackInput::text(initial, catalog~).to_song()).start()
  p_reordered
  .compile(@mini.PlaybackInput::text(initial, catalog~).to_song())
  .start()
  p_static
  .compile(@mini.PlaybackInput::text(initial_static, catalog~).to_song())
  .start()
  p_silence
  .compile(@mini.PlaybackInput::text(initial, catalog~).to_song())
  .start()

  let pre_ref = @render.capture(p_ref, Frames(2048))
  let pre_reordered = @render.capture(p_reordered, Frames(2048))
  ignore(@render.capture(p_static, Frames(2048)))
  ignore(@render.capture(p_silence, Frames(2048)))
  assert_true(audio_peak(pre_ref) > 0.04)
  assert_eq(audio_max_diff(pre_ref, pre_reordered), 0.0)

  // LiveReplace while the A3 voice is held, changing the control order in cue2.
  p_ref
  .compile(@mini.PlaybackInput::text(replaced_same_order, catalog~).to_song())
  .replace()
  p_reordered
  .compile(@mini.PlaybackInput::text(replaced_reordered, catalog~).to_song())
  .replace()
  p_static
  .compile(@mini.PlaybackInput::text(replaced_same_order, catalog~).to_song())
  .replace()
  p_silence
  .compile(@mini.PlaybackInput::text("bpm(240); silence()", catalog~).to_song())
  .replace()

  let post_ref = @render.capture(p_ref, Frames(16384))
  let post_reordered = @render.capture(p_reordered, Frames(16384))
  let post_static = @render.capture(p_static, Frames(16384))
  let post_silence = @render.capture(p_silence, Frames(16384))
  assert_true(audio_peak(post_ref) > 0.04)
  // Reordered cue2 controls produce bit-for-bit identical output to original order.
  assert_eq(audio_max_diff(post_ref, post_reordered), 0.0)
  // The held A3 voice continues following its original signals across LiveReplace.
  assert_true(audio_max_diff(post_reordered, post_static) > 0.01)
  // New E4 voices from cue2 actually fired during the post window alongside held A3.
  assert_true(audio_max_diff(post_reordered, post_silence) > 0.05)
}
