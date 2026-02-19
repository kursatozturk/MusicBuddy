// Metronome hook for visual beat display
// Uses JavaScript timer to drive the beat, sends tick events to LiveView

const Metronome = {
  mounted() {
    console.log("Metronome hook mounted");
    this.intervalId = null;
    this.currentBeat = 0;
    this.beats = parseInt(this.el.dataset.beats) || 4;

    // Handle start/stop events from LiveView
    this.handleEvent("start_metronome", ({bpm, beats}) => {
      this.startMetronome(bpm, beats);
    });

    this.handleEvent("stop_metronome", () => {
      this.stopMetronome();
    });
  },

  startMetronome(bpm, beats) {
    // Stop any existing metronome
    this.stopMetronome();

    // Check if metronome is enabled (data attribute)
    const enabled = this.el.dataset.enabled === "true";
    if (!enabled) {
      return;
    }

    this.beats = beats || 4;
    this.currentBeat = 0;

    // Calculate interval in ms: 60000ms / BPM
    const intervalMs = 60000 / bpm;

    console.log(`Starting metronome: ${bpm} BPM, ${this.beats} beats, interval: ${intervalMs}ms`);

    // Start the metronome timer
    this.intervalId = setInterval(() => {
      this.tick();
    }, intervalMs);

    // Immediately tick the first beat
    this.tick();
  },

  stopMetronome() {
    if (this.intervalId) {
      clearInterval(this.intervalId);
      this.intervalId = null;
    }
    this.currentBeat = 0;

    // Update all lights to off state
    this.updateLights(0);
  },

  tick() {
    // Advance to next beat (1-indexed, wrapping)
    this.currentBeat = (this.currentBeat % this.beats) + 1;

    // Send tick event to LiveView to update the UI
    this.pushEvent("metronome_tick", { beat: this.currentBeat });

    // Also update lights directly for immediate visual feedback
    this.updateLights(this.currentBeat);
  },

  updateLights(activeBeat) {
    // Update the light elements directly for immediate feedback
    for (let i = 1; i <= this.beats; i++) {
      const light = document.getElementById(`beat-light-${i}`);
      if (light) {
        if (i === activeBeat) {
          light.className = "w-10 h-10 rounded-full border-4 transition-all duration-75 bg-error border-error shadow-lg shadow-error/50";
        } else {
          light.className = "w-10 h-10 rounded-full border-4 transition-all duration-75 bg-base-300 border-base-content/20";
        }
      }
    }
  },

  updated() {
    // Check if enabled state changed
    const enabled = this.el.dataset.enabled === "true";
    const bpm = parseInt(this.el.dataset.bpm) || 120;
    const beats = parseInt(this.el.dataset.beats) || 4;

    if (enabled && !this.intervalId) {
      this.startMetronome(bpm, beats);
    } else if (!enabled && this.intervalId) {
      this.stopMetronome();
    }
  },

  destroyed() {
    this.stopMetronome();
    console.log("Metronome hook destroyed");
  }
};

export default Metronome;
