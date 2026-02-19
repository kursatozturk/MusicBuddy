defmodule MusicBuddy.Audio.NoteQuantizer do
  @moduledoc """
  Converts raw pitch and onset data into quantized musical notes with durations.

  Takes a stream of pitch values (Hz) and onset markers, groups them into notes,
  and quantizes their durations to standard musical values (whole, half, quarter, etc.).
  """

  # Frame duration in milliseconds (160 samples at 16kHz = 10ms per frame)
  @frame_duration_ms 10

  # Duration thresholds in ms for quantization (at 120 BPM, quarter = 500ms)
  # We use midpoints between durations for thresholding
  @duration_thresholds [
    # < 62ms -> sixteenth (31ms ideal at 120 BPM)
    {62, :sixteenth},
    # < 187ms -> eighth (125ms ideal)
    {187, :eighth},
    # < 375ms -> quarter (250ms ideal)
    {375, :quarter},
    # < 750ms -> half (500ms ideal)
    {750, :half},
    # < 1500ms -> whole (1000ms ideal)
    {1500, :whole}
  ]

  @doc """
  Quantizes pitch and onset data into musical notes.

  ## Parameters
  - `pitches`: List of pitch values in Hz (0.0 for unvoiced/silence)
  - `onsets`: List of booleans indicating note onsets
  - `opts`: Options
    - `:bpm` - Tempo in beats per minute (default: 120)
    - `:min_note_ms` - Minimum note duration in ms (default: 50)

  ## Returns
  List of note maps: `%{pitch: "C4", duration: :quarter, rest: false}`
  """
  def quantize(pitches, onsets, opts \\ []) do
    bpm = Keyword.get(opts, :bpm, 120)
    min_note_ms = Keyword.get(opts, :min_note_ms, 50)

    # Scale duration thresholds based on BPM
    scale = 120 / bpm

    pitches
    |> Enum.zip(onsets)
    |> segment_notes()
    |> Enum.map(fn segment ->
      process_segment(segment, scale, min_note_ms)
    end)
    |> Enum.reject(&is_nil/1)
  end

  # Segment the pitch/onset pairs into note groups
  # A new segment starts at each onset or when pitch changes significantly
  defp segment_notes(pairs) do
    pairs
    |> Enum.chunk_while(
      [],
      fn {pitch, onset}, acc ->
        cond do
          # Start new segment on onset (if not first frame)
          onset and acc != [] ->
            {:cont, Enum.reverse(acc), [{pitch, onset}]}

          # Continue current segment
          true ->
            {:cont, [{pitch, onset} | acc]}
        end
      end,
      fn
        [] -> {:cont, []}
        acc -> {:cont, Enum.reverse(acc), []}
      end
    )
    |> Enum.reject(&(&1 == []))
  end

  # Process a segment of frames into a single note
  defp process_segment(frames, bpm_scale, min_note_ms) do
    duration_ms = length(frames) * @frame_duration_ms

    # Skip very short segments
    if duration_ms < min_note_ms do
      nil
    else
      # Get the dominant pitch in this segment
      pitches = frames |> Enum.map(&elem(&1, 0)) |> Enum.filter(&(&1 > 0))

      if pitches == [] do
        # Rest (silence)
        %{
          pitch: nil,
          duration: quantize_duration(duration_ms, bpm_scale),
          rest: true
        }
      else
        # Note - use median pitch for stability
        median_pitch = median(pitches)

        %{
          pitch: hz_to_note_name(median_pitch),
          duration: quantize_duration(duration_ms, bpm_scale),
          rest: false
        }
      end
    end
  end

  # Quantize a duration in ms to the nearest musical duration
  defp quantize_duration(ms, bpm_scale) do
    scaled_ms = ms / bpm_scale

    @duration_thresholds
    |> Enum.find(fn {threshold, _duration} -> scaled_ms < threshold end)
    |> case do
      {_, duration} -> duration
      # Longer than whole note
      nil -> :whole
    end
  end

  # Convert Hz to note name (e.g., 440.0 -> "A4")
  defp hz_to_note_name(hz) when hz > 0 do
    # Calculate MIDI number
    midi = round(12 * :math.log2(hz / 440.0) + 69)

    notes = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
    octave = div(midi, 12) - 1
    note_index = rem(midi, 12)
    note = Enum.at(notes, note_index)

    "#{note}#{octave}"
  end

  defp hz_to_note_name(_), do: nil

  # Calculate median of a list
  defp median([]), do: 0

  defp median(list) do
    sorted = Enum.sort(list)
    len = length(sorted)
    mid = div(len, 2)

    if rem(len, 2) == 0 do
      (Enum.at(sorted, mid - 1) + Enum.at(sorted, mid)) / 2
    else
      Enum.at(sorted, mid)
    end
  end
end
