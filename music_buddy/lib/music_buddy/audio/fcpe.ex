defmodule MusicBuddy.Audio.FCPE do
  @moduledoc """
  FCPE (Fast Context-based Pitch Estimation) model wrapper with onset detection.
  Loads the ONNX model and runs inference on audio data.
  Returns both pitch estimates and note onset events.
  """

  use GenServer
  require Logger

  alias MusicBuddy.Audio.FCPEDecoder

  # Model configuration (must match dump_model_to_onnx.py)
  @sample_rate 16_000
  @hop_size 160

  # Onset detection configuration
  @onset_threshold 0.15
  # Minimum frames between onsets (debounce) - ~50ms at 160 hop / 16kHz
  @min_onset_gap 5

  # GenServer API

  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @doc """
  Run pitch and onset detection on audio samples.
  Audio should be a list of float samples at 16kHz.

  Returns a map:
    %{
      pitches: [float],  # Hz per frame (0.0 for unvoiced)
      onsets: [boolean]  # true where note onset detected
    }
  """
  def detect(audio_samples) when is_list(audio_samples) do
    GenServer.call(__MODULE__, {:detect, audio_samples}, 30_000)
  end

  @doc """
  Run pitch detection on audio samples (legacy API).
  Returns a list of detected pitches in Hz (one per frame).
  """
  def detect_pitch(audio_samples) when is_list(audio_samples) do
    %{pitches: pitches} = detect(audio_samples)
    pitches
  end

  @doc """
  Get the expected sample rate for audio input.
  """
  def sample_rate, do: @sample_rate

  @doc """
  Get the hop size (samples between frames).
  """
  def hop_size, do: @hop_size

  # GenServer callbacks

  @impl true
  def init(_opts) do
    model_path = Application.app_dir(:music_buddy, "priv/fcpe/fcpe_e2e.onnx")

    Logger.info("Loading FCPE model from #{model_path}")

    case load_model(model_path) do
      {:ok, model} ->
        Logger.info("FCPE model loaded successfully")
        {:ok, %{model: model}}

      {:error, reason} ->
        Logger.error("Failed to load FCPE model: #{inspect(reason)}")
        {:stop, reason}
    end
  end

  @impl true
  def handle_call({:detect, audio_samples}, _from, %{model: model} = state) do
    result = run_inference(model, audio_samples)
    {:reply, result, state}
  end

  # Private functions

  defp load_model(path) do
    try do
      model = Ortex.load(path)
      {:ok, model}
    rescue
      e -> {:error, e}
    end
  end

  defp run_inference(model, audio_samples) do
    # Create single tensor from all samples with shape {1, num_samples}
    audio_tensor =
      audio_samples
      |> Nx.tensor(type: {:f, 32})
      |> Nx.reshape({1, :auto})

    # Check RMS on entire chunk for silence detection
    rms = audio_tensor |> Nx.pow(2) |> Nx.mean() |> Nx.sqrt() |> Nx.to_number()

    if rms < 0.001 do
      # Silent chunk - return zeros matching expected output frames
      num_frames = div(length(audio_samples), @hop_size) + 1

      %{
        pitches: List.duplicate(0.0, num_frames),
        onsets: List.duplicate(false, num_frames)
      }
    else
      run_model(model, audio_tensor)
    end
  end

  defp run_model(model, audio_tensor) do
    {1, num_samples} = Nx.shape(audio_tensor)
    Logger.info("Running FCPE model on #{num_samples} samples")

    # Model outputs: {pitch_probs, onset_strength}
    {pitch_probs, onset_strength} = Ortex.run(model, {audio_tensor})

    # Transfer from Ortex backend to default Nx backend
    pitch_probs = Nx.backend_transfer(pitch_probs)
    onset_strength = Nx.backend_transfer(onset_strength)

    # Decode pitches and onsets
    pitches = decode_pitches(pitch_probs)
    onsets = detect_onsets(onset_strength)

    # Log summary
    onset_count = Enum.count(onsets, & &1)
    valid_pitch_count = Enum.count(pitches, &(&1 > 0))
    Logger.info("Detected #{onset_count} onsets, #{valid_pitch_count} voiced frames")

    %{pitches: pitches, onsets: onsets}
  end

  defp decode_pitches(pitch_probs) do
    # pitch_probs shape: {1, num_frames, 360}
    {1, num_frames, 360} = Nx.shape(pitch_probs)

    pitches =
      Enum.map(0..(num_frames - 1), fn frame_idx ->
        frame_probs = Nx.slice(pitch_probs, [0, frame_idx, 0], [1, 1, 360]) |> Nx.flatten()
        FCPEDecoder.decode(frame_probs)
      end)

    # Log median pitch for debugging
    valid_pitches = Enum.filter(pitches, &(&1 > 0))

    if length(valid_pitches) > 0 do
      sorted = Enum.sort(valid_pitches)
      median = Enum.at(sorted, div(length(sorted), 2))

      Logger.debug(
        "Decoded pitches - median: #{Float.round(median, 1)} Hz, count: #{length(valid_pitches)}/#{num_frames}"
      )
    end

    pitches
  end

  defp detect_onsets(onset_strength) do
    # onset_strength shape: {1, num_frames}
    {1, num_frames} = Nx.shape(onset_strength)

    # Convert to list
    strengths =
      onset_strength
      |> Nx.flatten()
      |> Nx.to_list()

    # Apply threshold and peak picking with debounce
    detect_onset_peaks(strengths, num_frames)
  end

  defp detect_onset_peaks(strengths, num_frames) do
    strengths
    |> Enum.with_index()
    |> Enum.reduce({[], -@min_onset_gap}, fn {strength, idx}, {onsets, last_onset_idx} ->
      is_above_threshold = strength > @onset_threshold

      # Check if it's a local maximum (peak)
      is_peak =
        is_above_threshold and
          is_local_peak(strengths, idx) and
          idx - last_onset_idx >= @min_onset_gap

      if is_peak do
        {[true | onsets], idx}
      else
        {[false | onsets], last_onset_idx}
      end
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  defp is_local_peak(strengths, idx) do
    current = Enum.at(strengths, idx)
    prev = if idx > 0, do: Enum.at(strengths, idx - 1), else: 0.0
    next = if idx < length(strengths) - 1, do: Enum.at(strengths, idx + 1), else: 0.0

    current >= prev and current >= next
  end
end
