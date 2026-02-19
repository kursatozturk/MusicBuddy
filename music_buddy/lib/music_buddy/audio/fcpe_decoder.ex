defmodule MusicBuddy.Audio.FCPEDecoder do
  @moduledoc """
  Decodes FCPE model output (360-bin probability vectors) into frequency (Hz).
  Mimics the Python torchfcpe local_argmax decoder behavior.
  """

  # Constants from FCPE model (must match Python implementation)
  @f0_min 32.70
  @f0_max 1975.5
  @f_ref 10.0
  @out_dims 360
  # 4 on each side = 9 bins total (matches Python's range(0,9))
  @window_size 4
  # Default confidence threshold (matches Python torchfcpe threshold=0.006)
  @default_threshold 0.006

  # Precomputed cent range (matching Python's cent_table)
  # ~1997.38
  @cent_min 1200.0 * :math.log2(@f0_min / @f_ref)
  # ~9181.34
  @cent_max 1200.0 * :math.log2(@f0_max / @f_ref)
  # ~20.01
  @cent_per_bin (@cent_max - @cent_min) / (@out_dims - 1)

  @doc """
  Converts the raw 360-bin probability vector into a frequency (Hz).
  Uses local_argmax decoder with thresholding (matches Python implementation).

  Returns 0.0 for unvoiced/low-confidence frames.
  """
  def decode(probs_tensor, threshold \\ @default_threshold) do
    # 1. Check confidence - if max probability is below threshold, return 0 (unvoiced)
    max_prob = Nx.reduce_max(probs_tensor) |> Nx.to_number()

    if max_prob < threshold do
      # Unvoiced/silence - matches Python's -INF masking behavior
      0.0
    else
      decode_confident(probs_tensor)
    end
  end

  defp decode_confident(probs_tensor) do
    # 1. Find the bin with the highest probability (center)
    center_bin = Nx.argmax(probs_tensor) |> Nx.to_number()

    # 2. Extract a 9-bin window around the center (Local Weighted Average)
    # Handle edge cases (if peak is at index 0 or 359)
    start_idx = max(0, center_bin - @window_size)
    end_idx = min(@out_dims - 1, center_bin + @window_size)
    window_len = end_idx - start_idx + 1

    # Slice the relevant probabilities
    window_probs = Nx.slice(probs_tensor, [start_idx], [window_len])

    # 3. Create cent values for the window bins (using exact cent_table formula)
    # cent_table[i] = cent_min + i * (cent_max - cent_min) / (out_dims - 1)
    window_cents =
      Nx.iota({window_len}, type: {:f, 32})
      |> Nx.add(start_idx)
      |> Nx.multiply(@cent_per_bin)
      |> Nx.add(@cent_min)

    # 4. Calculate Weighted Average in Cents
    # cents = sum(cent_table[window] * probs[window]) / sum(probs[window])
    weighted_cents_sum = Nx.sum(Nx.multiply(window_cents, window_probs))
    total_prob = Nx.sum(window_probs)
    avg_cents = Nx.divide(weighted_cents_sum, total_prob)

    # 5. Convert Cents to Hz: f0 = 10 * 2^(cents/1200)
    pow_exponent = Nx.divide(avg_cents, 1200.0)

    Nx.multiply(@f_ref, Nx.pow(2.0, pow_exponent))
    |> Nx.to_number()
  end
end
