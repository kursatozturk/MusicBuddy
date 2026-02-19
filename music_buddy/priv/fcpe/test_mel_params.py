#!/usr/bin/env python3
"""Check what mel parameters the original torchfcpe uses."""

import os

os.chdir(os.path.dirname(os.path.abspath(__file__)))

from torchfcpe import spawn_bundled_infer_model

device = "cpu"
model = spawn_bundled_infer_model(device=device)

# Check the wav2mel transform
wav2mel = model.wav2mel
print("wav2mel attributes:")
for attr in dir(wav2mel):
    if not attr.startswith("_"):
        try:
            val = getattr(wav2mel, attr)
            if not callable(val):
                print(f"  {attr}: {val}")
        except:
            pass

# Check if there's a mel_extractor or similar
print("\nModel attributes:")
for attr in [
    "sr",
    "sample_rate",
    "hop_size",
    "hop_length",
    "win_size",
    "win_length",
    "n_fft",
    "n_mels",
]:
    if hasattr(model, attr):
        print(f"  model.{attr}: {getattr(model, attr)}")
    if hasattr(wav2mel, attr):
        print(f"  wav2mel.{attr}: {getattr(wav2mel, attr)}")
