// Audio-owner adapter for the unified source/player ABI. All replies are
// immediate owner receipts; render is only used to refresh diagnostics.
// Indexed by the Wasm result code of player_update_input and friends.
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
      pendingCount: this.wasm.player_pending_count(),
      skippedCount: this.wasm.player_skipped_count(),
      rejectedCount: this.wasm.player_rejected_count(),
    };
  }

  // Refusals carry a diagnostic; an unknown status leaves `outcome` undefined,
  // which the page rejects as a protocol error.
  receipt(id, status, message) {
    const outcome = decodeAbiValue(status, OUTCOMES);
    const report = outcome === "accepted" ? {} : { message: message ?? this.errorMessage() };
    this.post({ type: "player-receipt", id, outcome, ...report, ...this.snapshot() });
  }

  // The wire is opaque here: the Wasm validates and decodes it.
  update(data, restart) {
    if (typeof data.input !== "string") {
      this.receipt(data.id, 1, "invalid playback input payload");
      return;
    }
    this.wasm.clear_playback_input();
    for (let i = 0; i < data.input.length; i++) this.wasm.push_playback_char(data.input.charCodeAt(i));
    const status = this.wasm[restart ? "player_restart_input" : "player_update_input"]();
    this.receipt(data.id, status);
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
        this.receipt(data.id, status);
        break;
      }
      case "player-pause": {
        const status = this.wasm.player_pause();
        this.receipt(data.id, status);
        break;
      }
    }
  }
}
