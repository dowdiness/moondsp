const PROOF_MODE_IDS = {
  "compiled-dsp": 0,
  "compiled-stereo-dsp": 1,
  "compiled-hot-swap-dsp": 2,
  "compiled-stereo-hot-swap-dsp": 3,
  "compiled-topology-edit-dsp": 4,
  "compiled-stereo-topology-edit-dsp": 5,
};

const ACTION_MESSAGES = {
  "queue-hot-swap": {
    mode: "compiled-hot-swap-dsp",
    actionId: 0,
    ack: "hot-swap-queued",
    error: "DspHotSwap queue_swap failed",
  },
  "queue-stereo-hot-swap": {
    mode: "compiled-stereo-hot-swap-dsp",
    actionId: 0,
    ack: "stereo-hot-swap-queued",
    error: "stereo DspHotSwap queue_swap failed",
  },
  "queue-topology-edit": {
    mode: "compiled-topology-edit-dsp",
    actionId: 0,
    ack: "topology-edit-queued",
    error: "DspTopologyController queue_topology_edit failed",
  },
  "queue-topology-delete-edit": {
    mode: "compiled-topology-edit-dsp",
    actionId: 1,
    ack: "topology-edit-queued",
    error: "DspTopologyController queue_topology_delete_edit failed",
  },
  "queue-stereo-topology-edit": {
    mode: "compiled-stereo-topology-edit-dsp",
    actionId: 0,
    ack: "stereo-topology-edit-queued",
    error: "stereo DspTopologyController queue_topology_edit failed",
  },
};

class MoonBitDspProcessor extends AudioWorkletProcessor {
  constructor(options) {
    super();
    const opts = options?.processorOptions ?? {};
    this.freq = Number(opts.initialFreq ?? 440.0);
    this.gain = Number(opts.initialGain ?? 0.3);
    this.pan = Number(opts.initialPan ?? 0.0);
    this.delaySamples = Number(opts.initialDelaySamples ?? 24);
    this.cutoff = Number(opts.initialCutoff ?? 1800.0);
    this.requestedMode = opts.mode ?? "compiled-stereo-dsp";
    this.forceStereoInitFailure = Boolean(opts.forceStereoInitFailure);
    this.activeMode = null;
    this.ready = false;
    this.initError = null;
    this.wasm = null;
    this.reportedRuntimeError = false;
    this.telemetryCountdown = 0;
    this.telemetryWarmupBlocks = 16;
    this.telemetrySequence = 0;
    this.firstBlockTelemetryReported = false;
    this.forceTelemetryBlocks = 0;
    this._leftPreview = new Float64Array(8);
    this._rightPreview = new Float64Array(8);

    this.port.onmessage = (event) => {
      const data = event.data;
      if (!data || typeof data !== "object") {
        return;
      }
      if (data.type === "set-freq") {
        this.freq = Number(data.value);
      } else if (data.type === "set-gain") {
        this.gain = Number(data.value);
      } else if (data.type === "set-pan") {
        this.pan = Number(data.value);
      } else if (data.type === "set-delay-samples") {
        this.delaySamples = Number(data.value);
      } else if (data.type === "set-cutoff") {
        this.cutoff = Number(data.value);
      } else if (data.type in ACTION_MESSAGES) {
        const spec = ACTION_MESSAGES[data.type];
        if (this.activeMode === spec.mode && this.wasm) {
          if (this.wasm.proof_action(spec.actionId)) {
            this.forceTelemetryBlocks = 2;
            this.port.postMessage({
              type: spec.ack,
              telemetrySequence: this.telemetrySequence,
            });
          } else {
            this.postProofError(spec.error);
          }
        }
      }
    };

    const wasmModule = opts.wasmModule;
    if (wasmModule) {
      this.initWasm(wasmModule);
    } else {
      this.initError = "Missing wasm module";
      this.port.postMessage({ type: "error", message: this.initError });
    }
  }

  async initWasm(wasmModule) {
    try {
      const importObject = {
        spectest: {
          print_char() {},
        },
        "moonbit:ffi": {
          make_closure(funcref, closure) {
            return funcref.bind(null, closure);
          },
        },
      };

      const instance = await WebAssembly.instantiate(wasmModule, importObject);
      this.wasm = instance.exports;
      this.wasm.proof_reset();
      if (this.forceStereoInitFailure) {
        this.wasm.set_force_stereo_init_failure(true);
      }

      const modeId = PROOF_MODE_IDS[this.requestedMode];
      if (modeId === undefined) {
        throw new Error(`Unsupported proof mode: ${this.requestedMode}`);
      }

      if (this.wasm.proof_init(modeId, sampleRate, 128)) {
        this.activeMode = this.requestedMode;
      } else if (
        this.requestedMode === "compiled-stereo-dsp" &&
        this.wasm.proof_init(PROOF_MODE_IDS["compiled-dsp"], sampleRate, 128)
      ) {
        this.activeMode = "compiled-dsp";
      } else {
        throw new Error(
          this.proofErrorMessage("Compiled browser graph failed to initialize"),
        );
      }

      this.ready = true;
      this.port.postMessage({
        type: "ready",
        exports: Object.keys(this.wasm),
        mode: this.activeMode,
      });
    } catch (error) {
      this.initError = error instanceof Error ? error.message : String(error);
      this.port.postMessage({ type: "error", message: this.initError });
    }
  }

  process(_inputs, outputs) {
    const output = outputs[0];
    if (!output || output.length === 0) {
      return true;
    }

    const left = output[0];
    const right = output[1];

    if (!this.ready || !this.wasm) {
      this.fillSilence(left, right);
      return true;
    }

    const processed = this.wasm.proof_process(
      this.freq,
      this.gain,
      this.pan,
      this.delaySamples,
      this.cutoff,
    );
    if (!processed) {
      this.fillSilence(left, right);
      this.reportRuntimeFailure("Browser proof block processing failed");
      return true;
    }

    for (let index = 0; index < left.length; index += 1) {
      left[index] = this.wasm.proof_left_sample(index);
      if (right) {
        right[index] = this.wasm.proof_right_sample(index);
      }
    }

    this.reportBlockTelemetry(left, right);
    return true;
  }

  fillSilence(left, right) {
    left.fill(0);
    if (right) {
      right.fill(0);
    }
  }

  proofErrorMessage(fallback) {
    if (this.wasm) {
      const len = this.wasm.proof_error_length();
      if (len > 0) {
        const codes = new Array(len);
        for (let i = 0; i < len; i += 1) {
          codes[i] = this.wasm.proof_error_char(i);
        }
        return String.fromCharCode(...codes);
      }
    }
    return fallback;
  }

  postProofError(fallback) {
    const code = this.wasm ? this.wasm.proof_error_code() : 0;
    this.port.postMessage({
      type: "error",
      message: this.proofErrorMessage(fallback),
      code,
    });
  }

  reportRuntimeFailure(fallback) {
    if (!this.reportedRuntimeError) {
      this.reportedRuntimeError = true;
      this.postProofError(fallback);
    }
  }

  reportBlockTelemetry(left, right) {
    let leftPeak = 0;
    let rightPeak = 0;
    for (let index = 0; index < left.length; index += 1) {
      leftPeak = Math.max(leftPeak, Math.abs(left[index]));
      if (right) {
        rightPeak = Math.max(rightPeak, Math.abs(right[index]));
      }
    }
    if (!right) {
      rightPeak = leftPeak;
    }

    const previewCount = Math.min(8, left.length);
    for (let index = 0; index < previewCount; index += 1) {
      this._leftPreview[index] = left[index];
      this._rightPreview[index] = right ? right[index] : left[index];
    }

    if (!this.firstBlockTelemetryReported) {
      this.firstBlockTelemetryReported = true;
      this.telemetrySequence += 1;
      this.port.postMessage({
        type: "telemetry",
        sequence: this.telemetrySequence,
        freq: this.freq,
        gain: this.gain,
        pan: this.pan,
        delaySamples: this.delaySamples,
        cutoff: this.cutoff,
        overallPeak: Math.max(leftPeak, rightPeak),
        leftPeak,
        rightPeak,
        leftPreview: Array.from(this._leftPreview),
        rightPreview: Array.from(this._rightPreview),
      });
      return;
    }

    if (this.forceTelemetryBlocks > 0) {
      this.forceTelemetryBlocks -= 1;
    } else if (this.telemetryWarmupBlocks > 0) {
      this.telemetryWarmupBlocks -= 1;
      return;
    } else if (this.telemetryCountdown > 0) {
      this.telemetryCountdown -= 1;
      return;
    } else {
      this.telemetryCountdown = 7;
    }

    this.telemetrySequence += 1;

    this.port.postMessage({
      type: "telemetry",
      sequence: this.telemetrySequence,
      freq: this.freq,
      gain: this.gain,
      pan: this.pan,
      delaySamples: this.delaySamples,
      cutoff: this.cutoff,
      overallPeak: Math.max(leftPeak, rightPeak),
      leftPeak,
      rightPeak,
      leftPreview: Array.from(this._leftPreview),
      rightPreview: Array.from(this._rightPreview),
    });
  }
}

registerProcessor("moonbit-dsp", MoonBitDspProcessor);
