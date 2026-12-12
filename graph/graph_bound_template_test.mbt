///|
test "prop: a gain default exists exactly when its authored inverse replays the coefficient" {
  let ctx = channels_context()
  @qc.quick_check_fn(fn(seed : Int32) {
    let gen = ChannelsGen(seed)
    let sign = if gen.next(2) == 0 { -1.0 } else { 1.0 }
    let scale_sign = if gen.next(2) == 0 { -1.0 } else { 1.0 }
    let (unit, amount, scale) : (@graph.ControlUnit, Double, Double) = match
      gen.next(8) {
      0 => {
        let factor = sign * (1 << gen.next(25)).to_double()
        (MidiToHz, factor * (1.0 - 0x1.0p-25), factor * 0x1.0p-1024)
      }
      1 =>
        (
          Linear,
          sign * 3.4028235677973362e38,
          scale_sign * 3.5 * (1 << gen.next(24)).to_double(),
        )
      2 =>
        (
          Linear,
          sign * (1.0 - (1 + gen.next(15)).to_double() * 0x1.0p-29),
          scale_sign * 0x1.0p-1024,
        )
      3 => (Linear, sign * gen.between(1.0, 2.0), 0x1.0p-1074)
      4 => (MidiToHz, -sign, sign)
      5 => (MidiToHz, -0.0, sign)
      6 => (MidiToHz, sign * gen.between(20.0, 20000.0), sign * 2.5)
      _ => (Linear, sign * gen.between(0.1, 2.0), 3.5)
    }
    let template : @graph.Patch[Int32] = @graph.Patch::build(p => {
      p.constant(1.0).gain(amount, bind=@graph.ParamBind(0, scale~, unit~))
    }) catch {
      _ => return false
    }
    let dsp = @graph.PatchRuntime(template, ctx) catch { _ => return false }
    guard dsp.set(0, -20000.0) is Applied else { return false }
    let candidate = match unit {
      Linear => amount / scale
      MidiToHz => @dsp.hz_to_midi(amount / scale)
    }
    let expected = if candidate.is_finite() && dsp.set(0, candidate) is Applied {
      dsp.process()
      if dsp.output().left()[0].reinterpret_as_int() ==
        Float::from_double(amount).reinterpret_as_int() {
        Some(candidate.reinterpret_as_uint64())
      } else {
        None
      }
    } else {
      None
    }
    template.bindings().default_value(0).map(d => d.reinterpret_as_uint64()) ==
    expected
  })
}

///|
test "prop: constant and clip defaults replay an accepted value with the same signal bits" {
  let ctx = channels_context()
  @qc.quick_check_fn_error(fn(seed : Int32) raise {
    let gen = ChannelsGen(seed)
    let n = gen.between(1.0, 2.0)
    for param in [@graph.NodeParam::Value, Threshold] {
      let (value, scale, unit) : (Double, Double, @graph.ControlUnit) = match
        gen.next(4) {
        0 => (n, 0x1.0p-1074, Linear)
        1 => (n, -n, MidiToHz)
        2 if param is Value => (0x1.fffffffffffffp1023, n, MidiToHz)
        _ => (n, 1.5, Linear)
      }
      let template : @graph.Patch[Int32] = @graph.Patch::build(p => {
        if param is Value {
          p.param(0, default=value, scale~, unit~).clip(2.0)
        } else {
          p.constant(3.0).clip(value, bind=@graph.ParamBind(0, scale~, unit~))
        }
      })
      let dsp = @graph.PatchRuntime(template, ctx)
      let candidate = match unit {
        Linear => value / scale
        MidiToHz => @dsp.hz_to_midi(value / scale)
      }
      let replay = unit.convert(candidate) * scale
      let expected = if candidate.is_finite() &&
        dsp.set(0, candidate) is Applied &&
        Float::from_double(replay).reinterpret_as_int() ==
        Float::from_double(value).reinterpret_as_int() {
        Some(candidate)
      } else {
        None
      }
      assert_eq(template.bindings().default_value(0), expected)
    }
  })
}

///|
test "prop: a shared key takes only its primary default, but writes must satisfy both targets" {
  let ctx = channels_context()
  @qc.quick_check_fn(fn(seed : Int32) {
    let gen = ChannelsGen(seed)
    let amount = (2 + gen.next(32)).to_double()
    let initial_pan = gen.between(-0.4, 0.4)
    let writable = gen.between(0.5, 1.0)
    for scale in [1.0, 0x1.0p-1074] {
      for gain_first in [true, false] {
        let template : @graph.Patch[Int32] = @graph.Patch::build_stereo(p => {
          if gain_first {
            p
            .constant(1.0)
            .gain(amount, bind=@graph.ParamBind(0, scale~))
            .pan(initial_pan, bind=@graph.ParamBind(0))
          } else {
            p
            .constant(1.0)
            .pan(initial_pan, bind=@graph.ParamBind(0))
            .gain(amount, bind=@graph.ParamBind(0, scale~))
          }
        }) catch {
          _ => return false
        }
        let expected = if !gain_first {
          Some(initial_pan)
        } else if scale == 1.0 {
          Some(amount)
        } else {
          None
        }
        guard template.bindings().default_value(0) == expected else {
          return false
        }
        let dsp = @graph.PatchRuntime(template, ctx, channels=Stereo) catch {
          _ => return false
        }
        guard dsp.set(0, writable) is Applied else { return false }
        if gain_first && scale == 1.0 {
          guard dsp.set(0, amount) is InvalidParamValue else { return false }
        }
        dsp.process()
        let pos = @dsp.PanPosition::from_valid(writable)
        let expected_left = Float::from_double(writable * scale) *
          @dsp.pan_left_gain(pos)
        guard (dsp.output().left()[0] - expected_left).abs() < (1.0e-5 : Float) else {
          return false
        }
      }
    }
    true
  })
}

///|
test "prop: MidiToHz converts score values as @dsp.midi_to_hz" {
  @qc.quick_check_fn(
    (bits : Int32) => {
      let pitch = bits.to_double() / 1000.0
      @graph.ControlUnit::MidiToHz.convert(pitch) == @dsp.midi_to_hz(pitch)
    },
    max_success=1000,
  )
}

///|
test "prop: a MidiToHz binding's default is its frequency as @dsp.hz_to_midi" {
  @qc.quick_check_fn((bits : Int32) => {
    let gen = ChannelsGen(bits)
    let hz = gen.between(20.0, 20000.0)
    let scale = gen.between(0.5, 2.0)
    let template : @graph.Patch[Int32] = @graph.Patch::build(p => {
      let freq = p.param(0, default=hz, unit=MidiToHz, scale~)
      p.sine(freq)
    }) catch {
      _ => return false
    }
    template.bindings().default_value(0) == Some(@dsp.hz_to_midi(hz / scale))
  })
}

///|
test "a gate opens its envelope when eliminated nodes are positioned before it" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=64)
  let ref_patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
    let level = p.constant(0.25)
    let gate = p.gate(Ctl::Gate("env"))
    let env = p.adsr(
      gate~,
      attack=0.001,
      decay=0.002,
      sustain=0.5,
      release=0.004,
    )
    level.apply_envelope(env, level=1.0)
  })
  // Folding `0.5 * 0.5` eliminates intermediate constants before `env`.
  let folded_patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
    let level = p.constant(0.5) * p.constant(0.5)
    let gate = p.gate(Ctl::Gate("env"))
    let env = p.adsr(
      gate~,
      attack=0.001,
      decay=0.002,
      sustain=0.5,
      release=0.004,
    )
    level.apply_envelope(env, level=1.0)
  })
  let reference = dsp_rig(@graph.PatchRuntime(ref_patch, ctx), ctx)
  let folded = dsp_rig(@graph.PatchRuntime(folded_patch, ctx), ctx)
  assert_true((reference.set)(Ctl::Gate("env"), 1.0) is Applied)
  assert_true((folded.set)(Ctl::Gate("env"), 1.0) is Applied)
  assert_eq(blocks_of(folded.block, 3), blocks_of(reference.block, 3))
}
