// Audio-owner adapter for the unified source/player ABI. All replies are
// immediate owner receipts; render is only used to refresh diagnostics.
const RESTART_REQUIRED = 2;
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
      pendingCount: this.wasm.player_pending_count(),
      skippedCount: this.wasm.player_skipped_count(),
    };
  }

  receipt(id, operation, status, message) {
    const snapshot = this.snapshot();
    this.post({ type: "player-receipt", id, operation, accepted: status === 0,
      restartRequired: status === RESTART_REQUIRED, message, ...snapshot });
  }

  // The wire is opaque here: the Wasm validates and decodes it.
  update(data, restart) {
    const operation = restart ? "restart" : "update";
    if (typeof data.input !== "string") {
      this.receipt(data.id, operation, 1, "invalid playback input payload");
      return;
    }
    this.wasm.clear_playback_input();
    for (let i = 0; i < data.input.length; i++) this.wasm.push_playback_char(data.input.charCodeAt(i));
    const status = this.wasm[restart ? "player_restart_input" : "player_update_input"]();
    this.receipt(data.id, operation, status, status === 0 ? "" : this.errorMessage());
  }

  handle(data) {
    if (!data || typeof data !== "object") return;
    if ((data.type === "player-update" || data.type === "player-restart" ||
         data.type === "player-play" || data.type === "player-pause") &&
        (!Number.isSafeInteger(data.id) || data.id <= 0)) {
      this.post({ type: "error", message: "invalid Player request id" });
      return;
    }
    switch (data.type) {
      case "player-update": this.update(data, false); break;
      case "player-restart": this.update(data, true); break;
      case "player-play": {
        const status = this.wasm.player_play();
        this.receipt(data.id, "play", status, status === 0 ? "" : this.errorMessage());
        break;
      }
      case "player-pause": {
        const status = this.wasm.player_pause();
        this.receipt(data.id, "pause", status, status === 0 ? "" : this.errorMessage());
        break;
      }
    }
  }
}
