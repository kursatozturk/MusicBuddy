defmodule MusicBuddyWeb.PitchLive do
  use MusicBuddyWeb, :live_view

  alias MusicBuddy.Audio.FCPE
  alias MusicBuddy.Audio.WavWriter
  alias MusicBuddy.Audio.NoteQuantizer
  alias MusicBuddy.Audio.ABCGenerator

  require Logger

  # === CONFIGURABLE PARAMETERS ===
  # Buffer size in seconds before processing (adjust this to tweak performance)
  @buffer_seconds 0.5
  # Sample rate (must match what JS sends)
  @sample_rate 16_000
  # Calculated buffer size in samples
  @buffer_size trunc(@buffer_seconds * @sample_rate)

  # Common BPM presets
  @bpm_presets [40, 60, 80, 100, 120, 140, 160, 180, 200]

  # Common tuning presets (semitones relative to standard)
  @tuning_presets [
    {0, "Standard"},
    {-1, "Half step down (Eb)"},
    {-2, "Whole step down (D)"},
    {-3, "1.5 steps down (C#)"},
    {-4, "2 steps down (C)"},
    {-5, "2.5 steps down (B)"},
    {1, "Half step up"},
    {2, "Whole step up"},
    {3, "1.5 steps up (D#)"},
    {4, "2 steps up (E)"},
    {5, "2.5 steps up (F#)"}
  ]

  @impl true
  def mount(_params, _session, socket) do
    Logger.info("PitchLive mounted. Buffer size: #{@buffer_size} samples (#{@buffer_seconds}s)")

    {:ok,
     assign(socket,
       listening: false,
       current_pitch: nil,
       current_note: nil,
       pitches: [],
       # Tuning configuration (semitones offset, negative = down)
       tuning_offset: 0,
       tuning_presets: @tuning_presets,
       # Session ID to track recording sessions
       session_id: nil,
       # Audio buffer for batching
       audio_buffer: [],
       buffer_size: @buffer_size,
       # Timeline tracking
       start_time: nil,
       elapsed_seconds: 0,
       # Map of second => list of notes
       timeline: %{},
       # Processed timeline for display: list of {second, dominant_note}
       timeline_display: [],
       # Debug: accumulate all audio samples
       all_audio_samples: [],
       last_saved_file: nil,
       # Onset tracking
       onset_count: 0,
       onsets_per_second: %{},
       # Sheet music
       abc_notation: "",
       accumulated_pitches: [],
       accumulated_onsets: [],
       last_notation_update: 0,
       # Metronome
       metronome_enabled: false,
       bpm: 120,
       bpm_presets: @bpm_presets,
       current_beat: 0,
       beats_per_measure: 4
     )}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <div class="min-h-screen bg-base-200 p-8">
      <div class="max-w-4xl mx-auto">
        <h1 class="text-4xl font-bold text-center mb-8">Pitch Detector</h1>

        <div class="card bg-base-100 shadow-xl">
          <div class="card-body items-center text-center">
            <!-- Tuning Configuration -->
            <form phx-change="set_tuning" class="w-full max-w-xs mb-6">
              <label class="label">
                <span class="label-text">Instrument Tuning</span>
                <span class="label-text-alt text-base-content/50">
                  {if @tuning_offset == 0,
                    do: "Standard",
                    else:
                      "#{abs(@tuning_offset)} semitone#{if abs(@tuning_offset) != 1, do: "s"} #{if @tuning_offset < 0, do: "down", else: "up"}"}
                </span>
              </label>
              <select
                class="select select-bordered w-full"
                name="tuning"
                disabled={@listening}
              >
                <%= for {offset, label} <- @tuning_presets do %>
                  <option value={offset} selected={@tuning_offset == offset}>
                    {label}
                  </option>
                <% end %>
              </select>
              <label class="label">
                <span class="label-text-alt text-base-content/50">
                  If your instrument is tuned down, detected notes are adjusted to show what you're playing.
                </span>
              </label>
            </form>
            
    <!-- Metronome Section -->
            <div class="w-full max-w-md mb-6 p-4 bg-base-200 rounded-lg">
              <div class="flex items-center justify-between mb-4">
                <h3 class="font-semibold">Metronome</h3>
                <label class="label cursor-pointer gap-2">
                  <span class="label-text">Enable</span>
                  <input
                    type="checkbox"
                    class="toggle toggle-primary"
                    checked={@metronome_enabled}
                    phx-click="toggle_metronome"
                    disabled={@listening}
                  />
                </label>
              </div>

              <%= if @metronome_enabled do %>
                <!-- BPM Control -->
                <div class="flex items-center gap-4 mb-4">
                  <label class="label">
                    <span class="label-text font-medium">BPM</span>
                  </label>
                  <select
                    class="select select-bordered select-sm"
                    phx-change="set_bpm"
                    name="bpm"
                    disabled={@listening}
                  >
                    <%= for preset <- @bpm_presets do %>
                      <option value={preset} selected={@bpm == preset}>
                        {preset}
                      </option>
                    <% end %>
                  </select>
                  <span class="text-lg font-mono font-bold text-primary">{@bpm}</span>
                </div>
                
    <!-- Visual Metronome - F1 style lights -->
                <div
                  id="metronome-display"
                  phx-hook="Metronome"
                  data-bpm={@bpm}
                  data-enabled={@metronome_enabled && @listening}
                  data-beats={@beats_per_measure}
                  class="flex justify-center gap-3"
                >
                  <%= for beat <- 1..@beats_per_measure do %>
                    <div
                      id={"beat-light-#{beat}"}
                      class={"w-10 h-10 rounded-full border-4 transition-all duration-75 " <>
                        if(@current_beat == beat,
                          do: "bg-error border-error shadow-lg shadow-error/50",
                          else: "bg-base-300 border-base-content/20")}
                    />
                  <% end %>
                </div>

                <p class="text-xs text-base-content/50 text-center mt-2">
                  Visual-only metronome (no sound to avoid interference)
                </p>
              <% end %>
            </div>
            
    <!-- Microphone control -->
            <div class="mb-8 flex items-center gap-8">
              <button
                id="mic-button"
                phx-hook="Microphone"
                class={"btn btn-circle btn-lg " <> if(@listening, do: "btn-error", else: "btn-primary")}
                phx-click="toggle_mic"
              >
                <svg
                  xmlns="http://www.w3.org/2000/svg"
                  fill="none"
                  viewBox="0 0 24 24"
                  stroke-width="1.5"
                  stroke="currentColor"
                  class="w-8 h-8"
                >
                  <%= if @listening do %>
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      d="M5.25 7.5A2.25 2.25 0 0 1 7.5 5.25h9a2.25 2.25 0 0 1 2.25 2.25v9a2.25 2.25 0 0 1-2.25 2.25h-9a2.25 2.25 0 0 1-2.25-2.25v-9Z"
                    />
                  <% else %>
                    <path
                      stroke-linecap="round"
                      stroke-linejoin="round"
                      d="M12 18.75a6 6 0 0 0 6-6v-1.5m-6 7.5a6 6 0 0 1-6-6v-1.5m6 7.5v3.75m-3.75 0h7.5M12 15.75a3 3 0 0 1-3-3V4.5a3 3 0 1 1 6 0v8.25a3 3 0 0 1-3 3Z"
                    />
                  <% end %>
                </svg>
              </button>
              
    <!-- Timer display -->
              <div class="text-2xl font-mono tabular-nums">
                {format_time(@elapsed_seconds)}
              </div>
            </div>

            <p class="text-sm text-base-content/70 mb-4">
              {if @listening, do: "Click to stop", else: "Click to start listening"}
            </p>
            
    <!-- Pitch visualization (live waveform) -->
            <div class="w-full h-24 bg-base-300 rounded-lg overflow-hidden mb-8">
              <div id="pitch-canvas" class="w-full h-full relative">
                <%= for {pitch, idx} <- Enum.with_index(Enum.take(@pitches, -50)) do %>
                  <% height = pitch_to_height(pitch) %>
                  <div
                    class="absolute bottom-0 w-1 bg-primary transition-all"
                    style={"left: #{idx * 2}%; height: #{height}%"}
                  >
                  </div>
                <% end %>
              </div>
            </div>
          </div>
        </div>
        
    <!-- Timeline Section -->
        <%= if @timeline_display != nil and is_list(@timeline_display) and length(@timeline_display) > 0 do %>
          <div class="card bg-base-100 shadow-xl mt-6">
            <div class="card-body">
              <h2 class="card-title mb-4">
                Timeline <span class="badge badge-secondary ml-2">{@onset_count} hits</span>
              </h2>
              
    <!-- Timeline visualization - wrapping grid -->
              <div class="flex flex-wrap gap-1">
                <%= for {second, note, onset_count} <- @timeline_display do %>
                  <div class={"flex flex-col items-center justify-center w-14 h-20 rounded-lg border-2 " <>
                    if(note, do: "border-primary bg-primary/10", else: "border-base-300 bg-base-200")}>
                    <!-- Note -->
                    <span class={"font-bold text-sm " <> if(note, do: "text-primary", else: "text-base-content/30")}>
                      {note || "—"}
                    </span>
                    <!-- Onset indicator -->
                    <%= if onset_count > 0 do %>
                      <div class="flex gap-0.5 mt-1">
                        <%= for _ <- 1..min(onset_count, 5) do %>
                          <div class="w-1.5 h-1.5 rounded-full bg-secondary"></div>
                        <% end %>
                        <%= if onset_count > 5 do %>
                          <span class="text-xs text-secondary">+{onset_count - 5}</span>
                        <% end %>
                      </div>
                    <% end %>
                    <!-- Second label -->
                    <span class="text-xs text-base-content/50 mt-1">
                      {second}s
                    </span>
                  </div>
                <% end %>
              </div>
            </div>
          </div>
        <% end %>
        
    <!-- Sheet Music Section -->
        <div class="card bg-base-100 shadow-xl mt-6">
          <div class="card-body">
            <h2 class="card-title">Sheet Music</h2>
            <div
              id="music-sheet"
              phx-hook="MusicSheet"
              phx-update="ignore"
              class="w-full min-h-[150px] overflow-x-auto"
            >
              <p class="text-base-content/50 text-center py-8">
                Start playing to see notes appear...
              </p>
            </div>
          </div>
        </div>
        
    <!-- Instructions -->
        <div class="mt-8 text-center text-base-content/60">
          <p>Click the microphone button and sing or play an instrument.</p>
          <p class="text-sm mt-2">The timeline shows the dominant note detected each second.</p>
        </div>
      </div>
    </div>
    """
  end

  @impl true
  def handle_event("set_tuning", %{"tuning" => tuning_str}, socket) do
    tuning_offset = String.to_integer(tuning_str)
    {:noreply, assign(socket, tuning_offset: tuning_offset)}
  end

  @impl true
  def handle_event("toggle_metronome", _params, socket) do
    {:noreply, assign(socket, metronome_enabled: !socket.assigns.metronome_enabled)}
  end

  @impl true
  def handle_event("set_bpm", %{"bpm" => bpm_str}, socket) do
    bpm = String.to_integer(bpm_str)
    {:noreply, assign(socket, bpm: bpm)}
  end

  @impl true
  def handle_event("metronome_tick", %{"beat" => beat}, socket) do
    {:noreply, assign(socket, current_beat: beat)}
  end

  @impl true
  def handle_event("toggle_mic", _params, socket) do
    new_listening = !socket.assigns.listening

    socket =
      if new_listening do
        # Generate a unique session ID for this recording
        session_id = System.unique_integer([:positive])
        Logger.info("Starting recording session: #{session_id}")

        # Starting - reset everything
        socket
        |> assign(
          listening: true,
          session_id: session_id,
          audio_buffer: [],
          start_time: System.monotonic_time(:millisecond),
          elapsed_seconds: 0,
          timeline: %{},
          timeline_display: [],
          pitches: [],
          all_audio_samples: [],
          last_saved_file: nil,
          onset_count: 0,
          onsets_per_second: %{},
          # Reset sheet music state
          abc_notation: "",
          accumulated_pitches: [],
          accumulated_onsets: [],
          last_notation_update: 0,
          # Reset metronome beat
          current_beat: 0
        )
        |> push_event("start_mic", %{session: session_id})
        |> push_event("start_metronome", %{
          bpm: socket.assigns.bpm,
          beats: socket.assigns.beats_per_measure
        })
      else
        # Stopping - process any remaining buffer, then save
        Logger.info("Stopping recording session: #{socket.assigns.session_id}")

        socket
        |> process_remaining_buffer()
        |> assign(
          listening: false,
          session_id: nil,
          audio_buffer: [],
          current_pitch: nil,
          current_note: nil
        )
        |> save_debug_audio()
        |> finalize_timeline()
        |> finalize_sheet_music()
        |> assign(current_beat: 0)
        |> push_event("stop_mic", %{})
        |> push_event("stop_metronome", %{})
      end

    {:noreply, socket}
  end

  @impl true
  def handle_event("clear_timeline", _params, socket) do
    {:noreply,
     socket
     |> assign(
       timeline: %{},
       timeline_display: [],
       elapsed_seconds: 0,
       pitches: [],
       all_audio_samples: [],
       abc_notation: "",
       accumulated_pitches: [],
       accumulated_onsets: [],
       last_notation_update: 0
     )
     |> push_event("update_notation", %{abc: ""})}
  end

  @impl true
  def handle_event("audio_data", %{"samples" => samples} = params, socket) do
    # Get the session from params (if sent by JS)
    event_session = params["session"]

    # Ignore audio data if not listening or from old session
    should_skip =
      not socket.assigns.listening or
        (event_session != nil and event_session != socket.assigns.session_id)

    if should_skip do
      {:noreply, socket}
    else
      # Add samples to buffer
      new_buffer = socket.assigns.audio_buffer ++ samples

      # Also accumulate for debug saving
      all_samples = socket.assigns.all_audio_samples ++ samples

      # Update elapsed time
      now = System.monotonic_time(:millisecond)
      elapsed_ms = now - socket.assigns.start_time
      current_second = div(elapsed_ms, 1000)

      # Check if buffer is full enough to process
      if length(new_buffer) >= @buffer_size do
        # Take exactly buffer_size samples to process
        {to_process, remaining} = Enum.split(new_buffer, @buffer_size)

        # Process the batch
        socket = process_audio_batch(socket, to_process, current_second)

        {:noreply,
         assign(socket,
           audio_buffer: remaining,
           all_audio_samples: all_samples,
           elapsed_seconds: current_second
         )}
      else
        # Not enough samples yet, just buffer
        {:noreply,
         assign(socket,
           audio_buffer: new_buffer,
           all_audio_samples: all_samples,
           elapsed_seconds: current_second
         )}
      end
    end
  end

  # Process a batch of audio samples
  defp process_audio_batch(socket, samples, current_second) do
    tuning_offset = socket.assigns.tuning_offset

    # Run pitch and onset detection on the batch
    %{pitches: pitches, onsets: onsets} = FCPE.detect(samples)

    # Filter valid pitches
    valid_pitches = Enum.filter(pitches, &(&1 > 50.0 and &1 < 2000.0))

    # Count onsets in this batch
    batch_onset_count = Enum.count(onsets, & &1)

    # Update onset tracking
    new_onset_count = socket.assigns.onset_count + batch_onset_count

    onsets_per_second =
      if batch_onset_count > 0 do
        current = Map.get(socket.assigns.onsets_per_second, current_second, 0)
        Map.put(socket.assigns.onsets_per_second, current_second, current + batch_onset_count)
      else
        socket.assigns.onsets_per_second
      end

    # Update timeline - add all detected notes to the current second
    timeline =
      valid_pitches
      |> Enum.reduce(socket.assigns.timeline, fn pitch, acc ->
        note = hz_to_note(pitch, tuning_offset)
        second_pitches = Map.get(acc, current_second, [])
        Map.put(acc, current_second, [note | second_pitches])
      end)

    # Update timeline display with onset info
    timeline_display = build_timeline_display(timeline, onsets_per_second, current_second)

    # Keep recent pitches for visualization
    new_pitches =
      (socket.assigns.pitches ++ pitches)
      |> Enum.take(-100)

    # Accumulate pitch/onset data for sheet music
    accumulated_pitches = socket.assigns.accumulated_pitches ++ pitches
    accumulated_onsets = socket.assigns.accumulated_onsets ++ onsets

    # Update sheet music every second
    socket =
      if current_second > socket.assigns.last_notation_update do
        update_sheet_music(socket, accumulated_pitches, accumulated_onsets, current_second)
      else
        assign(socket,
          accumulated_pitches: accumulated_pitches,
          accumulated_onsets: accumulated_onsets
        )
      end

    assign(socket,
      pitches: new_pitches,
      timeline: timeline,
      timeline_display: timeline_display,
      onset_count: new_onset_count,
      onsets_per_second: onsets_per_second
    )
  end

  # Generate and push updated sheet music notation
  defp update_sheet_music(socket, pitches, onsets, current_second) do
    # Get BPM from metronome (or default to 120)
    bpm = if socket.assigns.metronome_enabled, do: socket.assigns.bpm, else: 120

    # Quantize the accumulated notes using the current BPM
    notes = NoteQuantizer.quantize(pitches, onsets, bpm: bpm)

    # Generate ABC notation
    abc = ABCGenerator.generate(notes, time_signature: {4, 4}, key: "C")

    socket
    |> assign(
      abc_notation: abc,
      accumulated_pitches: pitches,
      accumulated_onsets: onsets,
      last_notation_update: current_second
    )
    |> push_event("update_notation", %{abc: abc})
  end

  # Final sheet music update when stopping
  defp finalize_sheet_music(socket) do
    pitches = socket.assigns.accumulated_pitches
    onsets = socket.assigns.accumulated_onsets

    if length(pitches) > 0 do
      # Get BPM from metronome (or default to 120)
      bpm = if socket.assigns.metronome_enabled, do: socket.assigns.bpm, else: 120

      notes = NoteQuantizer.quantize(pitches, onsets, bpm: bpm)
      abc = ABCGenerator.generate(notes, time_signature: {4, 4}, key: "C")

      socket
      |> assign(abc_notation: abc)
      |> push_event("update_notation", %{abc: abc})
    else
      socket
    end
  end

  # Process any remaining buffer when stopping
  defp process_remaining_buffer(socket) do
    buffer = socket.assigns.audio_buffer

    if length(buffer) > 100 do
      # Only process if we have a meaningful amount of samples
      current_second = socket.assigns.elapsed_seconds
      process_audio_batch(socket, buffer, current_second)
    else
      socket
    end
  end

  # Private helper functions

  defp save_debug_audio(socket) do
    samples = socket.assigns.all_audio_samples

    if length(samples) > 0 do
      # Generate unique filename with timestamp
      timestamp = DateTime.utc_now() |> DateTime.to_unix()
      filename = "debug_audio_#{timestamp}.wav"
      path = Path.join(Application.app_dir(:music_buddy, "priv"), filename)

      case WavWriter.write(samples, path) do
        :ok ->
          Logger.info(
            "Saved debug audio: #{path} (#{length(samples)} samples, #{Float.round(length(samples) / 16000, 2)}s)"
          )

          assign(socket, last_saved_file: path)

        {:error, reason} ->
          Logger.error("Failed to save debug audio: #{inspect(reason)}")
          socket
      end
    else
      Logger.warning("No audio samples to save")
      socket
    end
  end

  defp finalize_timeline(socket) do
    timeline_display =
      build_timeline_display(
        socket.assigns.timeline,
        socket.assigns.onsets_per_second,
        socket.assigns.elapsed_seconds + 1
      )

    assign(socket, timeline_display: timeline_display)
  end

  defp build_timeline_display(timeline, onsets_per_second, up_to_second) do
    for second <- 0..max(0, up_to_second) do
      notes = Map.get(timeline, second, [])
      onset_count = Map.get(onsets_per_second, second, 0)
      dominant_note = find_dominant_note(notes)
      {second, dominant_note, onset_count}
    end
  end

  defp find_dominant_note([]), do: nil

  defp find_dominant_note(notes) do
    notes
    |> Enum.frequencies()
    |> Enum.max_by(fn {_note, count} -> count end, fn -> {nil, 0} end)
    |> elem(0)
  end

  defp pitch_to_height(pitch) when pitch > 50 and pitch < 2000 do
    min_pitch = 80
    max_pitch = 880
    pitch = max(min_pitch, min(max_pitch, pitch))
    (pitch - min_pitch) / (max_pitch - min_pitch) * 100
  end

  defp pitch_to_height(_), do: 0

  # Convert Hz to note name with tuning offset adjustment.
  defp hz_to_note(hz, tuning_offset) when is_number(hz) and hz > 0 do
    # Calculate MIDI number from detected frequency
    detected_midi = round(12 * :math.log2(hz / 440.0) + 69)

    # Adjust for tuning
    actual_midi = detected_midi + tuning_offset

    notes = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    octave = div(actual_midi, 12) - 1
    note_index = rem(actual_midi, 12)
    note_index = if note_index < 0, do: note_index + 12, else: note_index
    note = Enum.at(notes, note_index)

    "#{note}#{octave}"
  end

  defp hz_to_note(_, _), do: nil

  defp format_time(seconds) do
    mins = div(seconds, 60)
    secs = rem(seconds, 60)

    "#{String.pad_leading(Integer.to_string(mins), 2, "0")}:#{String.pad_leading(Integer.to_string(secs), 2, "0")}"
  end
end
