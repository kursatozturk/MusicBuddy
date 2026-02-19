// Microphone hook for capturing audio and sending to LiveView
const Microphone = {
  mounted() {
    console.log("Microphone hook mounted on element:", this.el.id);
    this.audioContext = null;
    this.mediaStream = null;
    this.processor = null;
    this.source = null;
    this.stopped = true; // Start in stopped state
    this.sessionId = null; // Session ID from server

    // Target sample rate for FCPE model
    this.targetSampleRate = 16000;
    // Buffer size - send ~100ms of audio at a time (at target rate)
    this.bufferSize = 1600; // 100ms at 16kHz

    // Handle start/stop events from LiveView
    this.handleEvent("start_mic", (payload) => {
      console.log("Received start_mic event with session:", payload.session);
      this.sessionId = payload.session;
      this.startListening();
    });
    this.handleEvent("stop_mic", () => {
      console.log("Received stop_mic event");
      this.sessionId = null;
      this.stopListening();
    });

    // Also listen for direct clicks on the button to toggle
    // This provides immediate feedback even if LiveView events are delayed
    this.el.addEventListener("click", () => {
      console.log("Button clicked directly, stopped:", this.stopped);
      // If currently recording, stop immediately
      if (!this.stopped) {
        console.log("Stopping immediately on click");
        this.stopListening();
      }
    });
  },

  async startListening() {
    if (!this.stopped) {
      console.log("Already listening, ignoring start");
      return;
    }

    this.stopped = false; // Set this FIRST to allow sending

    try {
      // Request microphone access - let browser use native sample rate
      this.mediaStream = await navigator.mediaDevices.getUserMedia({
        audio: {
          echoCancellation: false,
          noiseSuppression: false,
          autoGainControl: false,
        },
      });

      // Create audio context - use default sample rate to match the stream
      this.audioContext = new AudioContext();

      const sourceSampleRate = this.audioContext.sampleRate;
      console.log(
        `Audio context sample rate: ${sourceSampleRate}, target: ${this.targetSampleRate}, ratio: ${sourceSampleRate / this.targetSampleRate}`,
      );

      // Create source from microphone
      this.source = this.audioContext.createMediaStreamSource(this.mediaStream);

      // Use AudioWorklet for processing and resampling
      await this.audioContext.audioWorklet.addModule(
        "/assets/js/audio-processor.js",
      );
      this.processor = new AudioWorkletNode(
        this.audioContext,
        "audio-processor",
        {
          processorOptions: {
            targetSampleRate: this.targetSampleRate,
            sourceSampleRate: sourceSampleRate,
            bufferSize: this.bufferSize,
          },
        },
      );

      // Store reference to this for the callback
      const self = this;

      // Handle audio data from processor
      this.processor.port.onmessage = (event) => {
        // Check stopped flag before sending
        if (self.stopped) {
          return;
        }
        if (event.data.type === "audio") {
          // Include session ID so server can ignore stale events
          self.pushEvent("audio_data", {
            samples: event.data.samples,
            session: self.sessionId,
          });
        }
      };

      // Connect the audio graph
      this.source.connect(this.processor);
      // Don't connect to destination (we don't want to hear ourselves)

      console.log("Microphone started successfully");
    } catch (error) {
      console.error("Error starting microphone:", error);
      this.stopped = true;
      // Notify LiveView of the error
      this.pushEvent("toggle_mic", {});
    }
  },

  stopListening() {
    console.log("stopListening called, stopped was:", this.stopped);

    // Set stopped flag FIRST to immediately stop sending data
    this.stopped = true;

    // Disconnect source first
    if (this.source) {
      try {
        this.source.disconnect();
      } catch (e) {
        console.log("Source disconnect error:", e);
      }
      this.source = null;
    }

    // Stop listening for messages
    if (this.processor) {
      try {
        this.processor.port.onmessage = null;
        this.processor.disconnect();
      } catch (e) {
        console.log("Processor disconnect error:", e);
      }
      this.processor = null;
    }

    // Close audio context
    if (this.audioContext) {
      try {
        this.audioContext.close();
      } catch (e) {
        console.log("AudioContext close error:", e);
      }
      this.audioContext = null;
    }

    // Stop media stream tracks
    if (this.mediaStream) {
      try {
        this.mediaStream.getTracks().forEach((track) => {
          track.stop();
          console.log("Stopped track:", track.kind);
        });
      } catch (e) {
        console.log("MediaStream stop error:", e);
      }
      this.mediaStream = null;
    }

    console.log("Microphone fully stopped");
  },

  destroyed() {
    console.log("Microphone hook destroyed");
    this.stopListening();
  },
};

export default Microphone;
