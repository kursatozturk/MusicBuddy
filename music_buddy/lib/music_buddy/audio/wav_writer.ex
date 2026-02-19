defmodule MusicBuddy.Audio.WavWriter do
  @moduledoc """
  Simple WAV file writer for debugging audio capture.
  """

  @sample_rate 16_000
  @bits_per_sample 16
  @num_channels 1

  @doc """
  Write audio samples (list of floats -1.0 to 1.0) to a WAV file.
  """
  def write(samples, path) when is_list(samples) do
    # Convert float samples to 16-bit integers
    int_samples = Enum.map(samples, fn sample ->
      # Clamp to -1.0 to 1.0 range
      clamped = max(-1.0, min(1.0, sample))
      # Convert to 16-bit signed integer
      round(clamped * 32767)
    end)

    # Create binary data
    sample_data = int_samples
    |> Enum.map(fn sample -> <<sample::little-signed-16>> end)
    |> IO.iodata_to_binary()

    data_size = byte_size(sample_data)
    file_size = 36 + data_size

    # Calculate header values (must be integers)
    byte_rate = div(@sample_rate * @num_channels * @bits_per_sample, 8)
    block_align = div(@num_channels * @bits_per_sample, 8)

    # Build WAV header
    header = <<
      # RIFF header
      "RIFF",
      file_size::little-32,
      "WAVE",
      # fmt subchunk
      "fmt ",
      16::little-32,                           # Subchunk1Size (16 for PCM)
      1::little-16,                            # AudioFormat (1 = PCM)
      @num_channels::little-16,                # NumChannels
      @sample_rate::little-32,                 # SampleRate
      byte_rate::little-32,                    # ByteRate
      block_align::little-16,                  # BlockAlign
      @bits_per_sample::little-16,             # BitsPerSample
      # data subchunk
      "data",
      data_size::little-32
    >>

    File.write(path, header <> sample_data)
  end
end
