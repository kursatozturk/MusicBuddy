defmodule MusicBuddy.Audio.ABCGenerator do
  @moduledoc """
  Generates ABC notation strings from quantized musical notes.

  ABC notation is a text-based music notation format that can be rendered
  by libraries like ABCjs into standard sheet music.
  """

  @doc """
  Generates an ABC notation string from a list of quantized notes.

  ## Parameters
  - `notes`: List of note maps from NoteQuantizer
  - `opts`: Options
    - `:time_signature` - Tuple like {4, 4} (default: {4, 4})
    - `:key` - Key signature string (default: "C")
    - `:title` - Optional title for the piece

  ## Returns
  ABC notation string ready for rendering.
  """
  def generate(notes, opts \\ []) do
    time_sig = Keyword.get(opts, :time_signature, {4, 4})
    key = Keyword.get(opts, :key, "C")
    title = Keyword.get(opts, :title, "Live Recording")

    header = build_header(title, time_sig, key)
    body = build_body(notes, time_sig)

    header <> body
  end

  defp build_header(title, {beats, beat_value}, key) do
    """
    X:1
    T:#{title}
    M:#{beats}/#{beat_value}
    L:1/8
    K:#{key}
    """
  end

  defp build_body(notes, time_sig) do
    notes
    |> Enum.map(&note_to_abc/1)
    |> add_bar_lines(time_sig)
    |> Enum.join(" ")
  end

  # Convert a note map to ABC notation
  defp note_to_abc(%{rest: true, duration: duration}) do
    "z" <> duration_to_abc(duration)
  end

  defp note_to_abc(%{pitch: pitch, duration: duration, rest: false}) do
    pitch_to_abc(pitch) <> duration_to_abc(duration)
  end

  # Convert pitch name (e.g., "C4") to ABC notation
  defp pitch_to_abc(nil), do: "z"

  defp pitch_to_abc(pitch) do
    # Parse pitch name like "C#4" or "Ab5"
    case Regex.run(~r/^([A-Ga-g])([#b]?)(\d+)$/, pitch) do
      [_, note, accidental, octave_str] ->
        octave = String.to_integer(octave_str)
        build_abc_pitch(note, accidental, octave)

      _ ->
        # Invalid pitch, treat as rest
        "z"
    end
  end

  defp build_abc_pitch(note, accidental, octave) do
    # ABC notation:
    # C D E F G A B = octave 4
    # c d e f g a b = octave 5
    # C, D, E, = octave 3
    # c' d' e' = octave 6

    acc =
      case accidental do
        "#" -> "^"
        "b" -> "_"
        _ -> ""
      end

    base_note = String.upcase(note)

    abc_note =
      cond do
        octave <= 3 ->
          # Use uppercase with commas for low octaves
          commas = String.duplicate(",", 4 - octave)
          acc <> base_note <> commas

        octave == 4 ->
          # Uppercase, no modifier
          acc <> base_note

        octave == 5 ->
          # Lowercase
          acc <> String.downcase(base_note)

        octave >= 6 ->
          # Lowercase with apostrophes
          apostrophes = String.duplicate("'", octave - 5)
          acc <> String.downcase(base_note) <> apostrophes
      end

    abc_note
  end

  # Convert duration atom to ABC duration modifier
  # In ABC with L:1/8, the default note is an eighth note
  # Half of eighth
  defp duration_to_abc(:sixteenth), do: "/2"
  # Default (1 unit)
  defp duration_to_abc(:eighth), do: ""
  # 2 eighths
  defp duration_to_abc(:quarter), do: "2"
  # 4 eighths
  defp duration_to_abc(:half), do: "4"
  # 8 eighths
  defp duration_to_abc(:whole), do: "8"

  # Add bar lines based on time signature
  defp add_bar_lines(abc_notes, {beats, beat_value}) do
    # Calculate how many eighth notes per bar
    # For 4/4: 4 beats * (8/4) = 8 eighth notes per bar
    eighths_per_bar = beats * div(8, beat_value)

    abc_notes
    |> Enum.reduce({[], 0}, fn note, {acc, current_eighths} ->
      note_eighths = note_duration_in_eighths(note)
      new_total = current_eighths + note_eighths

      if new_total >= eighths_per_bar do
        # Add bar line after this note
        {["|", note | acc], new_total - eighths_per_bar}
      else
        {[note | acc], new_total}
      end
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  # Get duration in eighth notes from ABC notation
  defp note_duration_in_eighths(abc_note) do
    cond do
      String.contains?(abc_note, "/2") -> 0.5
      String.contains?(abc_note, "8") -> 8
      String.contains?(abc_note, "4") -> 4
      String.contains?(abc_note, "2") -> 2
      true -> 1
    end
  end
end
