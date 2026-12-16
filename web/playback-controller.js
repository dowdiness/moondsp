const OUTCOMES = ["accepted", "rejected", "restart-required"];
const PLAYBACK_STATES = ["Empty", "Ready", "Playing", "Paused", "Ended", "Fault"];
const PLAYBACK_MODES = ["none", "pattern", "song"];

function decodeAbiValue(value, values) {
  return Number.isInteger(value) && value >= 0 && value < values.length ? values[value] : undefined;
}

export class PlaybackController {
  constructor(wasm, post) {
    this.wasm = wasm;
    this.post = post;
  }

  errorMessage() {
    const codes = [];
    for (let i = 0; i < this.wasm.get_playback_error_length(); i++) {
      codes.push(this.wasm.get_playback_error_char(i));
    }
    return codes.map(code => String.fromCharCode(code)).join("") || "playback request failed";
  }

  snapshot() {
    return {
      state: decodeAbiValue(this.wasm.player_state(), PLAYBACK_STATES),
      mode: decodeAbiValue(this.wasm.player_mode(), PLAYBACK_MODES),
      cyclePosition: this.wasm.scheduler_cycle_position(),
      samplePosition: this.wasm.scheduler_sample_position(),
      tempo: this.wasm.scheduler_bpm(),
      rejectedCount: this.wasm.player_rejected_count(),
    };
  }

  // Refusals carry a diagnostic; an unknown status leaves `outcome` undefined,
  // which the page rejects as a protocol error.
  receipt(id, run, status, message) {
    const outcome = decodeAbiValue(status, OUTCOMES);
    const report = outcome === "accepted" ? {} : { message: message ?? this.errorMessage() };
    this.post({ type: "player-receipt", id, run, outcome, ...report, ...this.snapshot() });
  }


  decision(id, code, run) {
    switch (code) {
      case 1: return this.receipt(id, run, 0);
      case 2: return this.receipt(id, run, 2, "song layout changed; restart required");
      case 3: return;
      case 4: return this.receipt(id, run, 1, "repeat shorter than one audio block");
      case 5: return this.receipt(id, run, 1, "song end out of range");
      case 6: return this.receipt(id, run, 1, "evaluation limit exceeded");
      default: throw Error("Broken playback session");
    }
  }

  handle(data) {
    if (!data || typeof data !== "object") return;
    if ((data.type === "player-play" || data.type === "player-pause") &&
        (!Number.isInteger(data.id) || data.id <= 0 || data.id > 0x7fffffff)) {
      this.post({ type: "error", message: "invalid Player request id" });
      return;
    }
    switch (data.type) {
      case "player-play": {
        const status = this.wasm.player_play();
        this.receipt(data.id, data.run, status);
        break;
      }
      case "player-pause": {
        const status = this.wasm.player_pause();
        this.receipt(data.id, data.run, status);
        break;
      }
    }
  }
}
