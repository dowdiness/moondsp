import { instantiateMoonBitWasm } from "./moonbit-wasm.js";
import { PlaybackController } from "./playback-controller.js";
import { OnsetRing, SignalRing } from "./playback-observations.js";
import { SampleLoader } from "./sample-loader.js";
import { connectScores, LOCAL_SAMPLES } from "./score-arena.js";

/** Messages about bank samples, which the sample loader takes. */
const SAMPLE_MESSAGES = new Set(["sample-layout", "sample-pending", "sample-load", "sample-failed", "sample-report"]);

class MoonDspSchedulerProcessor extends AudioWorkletProcessor {
  constructor(options) {
    super();
    this.ready = false;
    this.wasm = null;
    this.reportedRuntimeError = false;
    this.reportedInitError = false;
    this.pendingCommands = [];
    this.playback = null;
    this.graphInitialized = false;
    this.graphBlockSize = 0;
    this.statusCountdown = 0;
    const onsetBuffer = options?.processorOptions?.onsetBuffer;
    this.onsets = onsetBuffer ? new OnsetRing(onsetBuffer) : null;
    const signalBuffer = options?.processorOptions?.signalBuffer;
    this.signals = signalBuffer ? new SignalRing(signalBuffer) : null;
    this.onsetGeneration = 0;
    this.samples = null;
    this.memory = options.processorOptions.memory;
    this.reader = options.processorOptions.reader;
    this.reportScore = (id, code, run) => {
      this.playback.decision(id, code, run);
    };

    this.port.onmessage = (event) => {
      const data = event.data;
      if (!data || typeof data !== "object") return;
      // The store exists from construction, so samples queue at once.
      if (SAMPLE_MESSAGES.has(data.type) && this.samples) {
        this.samples.receive(data);
        return;
      }
      if (!this.wasm || !this.graphInitialized) {
        this.pendingCommands.push(data);
        return;
      }
      this.dispatchCommand(data);
    };

    const wasmModule = options?.processorOptions?.wasmModule;
    if (wasmModule) {
      this.initWasm(wasmModule);
    } else {
      this.port.postMessage({ type: "error", message: "Missing wasm module" });
    }
  }
  dispatchCommand(data) {
    if ((data.type === "player-play" || data.type === "player-pause") && data.run !== this.scores.enterRun()) return;
    if (Number.isSafeInteger(data.onsetGeneration) && data.onsetGeneration > 0) {
      this.onsetGeneration = data.onsetGeneration;
      this.wasm.player_onset_clear();
      this.wasm.player_signal_clear();
    }
    if (data.type === "observe-onsets") return;
    if (SAMPLE_MESSAGES.has(data.type)) {
      this.samples.receive(data);
      return;
    }
    if (data.type === "player-play" || data.type === "player-pause") {
      this.playback.handle(data);
    } else if (data.type === "set-scheduler-gain") {
      if (!this.wasm.set_scheduler_gain(Number(data.gain))) {
        this.postError(`Scheduler gain ${data.gain} is outside 0..1`);
      }
    }
  }

  // Synchronous, so the sample store exists before the first process() call:
  // making it takes 15-20 ms (ADR-0026 Decision 6). A render quantum waits
  // for this constructor, while the page's gain is still 0.
  initWasm(wasmModule) {
    try {
      const instance = instantiateMoonBitWasm(wasmModule);
      this.wasm = instance.exports;

      const missingExports = this.missingExports([
        "init_scheduler_graph", "process_scheduler_block",
        "scheduler_left_sample", "scheduler_right_sample",
        "set_scheduler_gain", "scheduler_bpm",
        "clear_sample_name", "push_sample_char", "connect_scores", "pools", "key_mask",
        "decide", "base", "grant", "stop_run", "player_play", "player_pause",
        "player_state", "player_rejected_count",
        "player_mode", "scheduler_cycle_position",
        "scheduler_sample_position", "get_playback_error_length", "get_playback_error_char",
        "player_onset_enable", "player_onset_count", "player_onset_field",
        "player_onset_clear", "player_onset_dropped",
        "init_sample_store", "sample_bank_capacity", "sample_bank_count", "sample_bank_name_length",
        "sample_bank_name_char", "sample_layout_stage", "sample_layout_commit", "sample_load_begin", "sample_load_append",
        "sample_load_commit", "sample_loaded", "sample_reserve",
        "player_signal_enable", "player_signal_count", "player_signal_field",
        "player_signal_clear", "player_signal_dropped",
      ]);
      if (missingExports.length > 0) {
        throw new Error(`Scheduler browser exports not found: ${missingExports.join(", ")}`);
      }

      this.playback = new PlaybackController(this.wasm, reply => this.port.postMessage(reply));
      if (!this.wasm.init_sample_store(sampleRate)) throw new Error("Sample store initialization failed");
      const header = new Int32Array(this.memory.buffer);
      this.samples = new SampleLoader(this.wasm, message => this.port.postMessage(message),
        count => Atomics.store(header, LOCAL_SAMPLES, count));
      this.ready = true;
    } catch (error) {
      this.ready = false;
      this.port.postMessage({
        type: "error",
        message: error instanceof Error ? error.message : String(error),
      });
    }
  }

  ensureSchedulerGraph(blockSize) {
    if (this.graphInitialized && this.graphBlockSize === blockSize) {
      return true;
    }
    if (this.graphInitialized) {
      if (!this.reportedInitError) {
        this.reportedInitError = true;
        this.postError("Audio block size changed; rebuild the audio engine");
      }
      return false;
    }
    const ok = this.wasm.init_scheduler_graph(blockSize);
    this.graphInitialized = ok;
    this.graphBlockSize = ok ? blockSize : 0;
    if (ok) {
      // Set the live level before a worker can publish the first score.
      this.wasm.set_scheduler_gain(0.6);
      this.scores = connectScores(this.memory, this.reader, this.wasm, sampleRate, blockSize);
      this.wasm.player_onset_enable(this.onsets ? 1 : 0);
      this.wasm.player_signal_enable(this.signals ? 1 : 0);
      // The page checks sources against the format the player really runs in.
      this.port.postMessage({ type: "ready", mode: "scheduler-dsp", sampleRate, blockSize });
      this.applySchedulerState();
    } else if (!this.reportedInitError) {
      this.reportedInitError = true;
      this.postError(this.browserErrorMessage("Scheduler graph initialization failed"));
    }
    return ok;
  }

  applySchedulerState() {
    const pending = this.pendingCommands;
    this.pendingCommands = [];
    for (const command of pending) this.dispatchCommand(command);
  }

  process(_inputs, outputs) {
    const output = outputs[0];
    if (!output || output.length === 0) {
      return true;
    }

    const left = output[0];
    const right = output[1];
    if (!this.ready || !this.wasm || !this.ensureSchedulerGraph(left.length)) {
      this.fillSilence(left, right);
      return true;
    }

    // Copy before rendering, so a waveform finished now plays in this block.
    this.samples.step();
    this.scores.boundary(this.reportScore);
    const engineBlockStart = this.onsets || this.signals ? this.wasm.scheduler_sample_position() : 0;
    const processed = this.wasm.process_scheduler_block();
    if (!processed) {
      this.fillSilence(left, right);
      if (!this.reportedRuntimeError) {
        this.reportedRuntimeError = true;
        this.postError(this.playback.errorMessage());
      }
      return true;
    }
    if (this.onsets) {
      this.onsets.write(this.wasm, engineBlockStart, currentTime, sampleRate, this.onsetGeneration);
    }
    if (this.signals) {
      this.signals.write(this.wasm, engineBlockStart, currentTime, sampleRate, this.onsetGeneration);
    }

    this.statusCountdown -= 1;
    if (this.statusCountdown <= 0) {
      this.statusCountdown = 32;
      this.playback.reportStatus(this.scores.run);
    }

    for (let index = 0; index < left.length; index += 1) {
      left[index] = this.wasm.scheduler_left_sample(index);
      if (right) {
        right[index] = this.wasm.scheduler_right_sample(index);
      }
    }
    return true;
  }

  missingExports(names) {
    return names.filter((name) => typeof this.wasm[name] !== "function");
  }

  postError(message) {
    this.port.postMessage({ type: "error", message });
  }

  fillSilence(left, right) {
    left.fill(0);
    if (right) {
      right.fill(0);
    }
  }

  parseErrorMessage(lengthExport, charExport, fallback) {
    if (this.wasm &&
        typeof this.wasm[lengthExport] === "function" &&
        typeof this.wasm[charExport] === "function") {
      const len = this.wasm[lengthExport]();
      if (len > 0) {
        const codes = new Array(len);
        for (let i = 0; i < len; i += 1) {
          codes[i] = this.wasm[charExport](i);
        }
        return String.fromCharCode(...codes);
      }
    }
    return fallback;
  }

  browserErrorMessage(fallback) {
    return this.parseErrorMessage("get_playback_error_length", "get_playback_error_char", fallback);
  }
}

registerProcessor("moondsp-scheduler", MoonDspSchedulerProcessor);
