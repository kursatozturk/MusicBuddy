#!/usr/bin/env python3
"""Compare mel outputs between wrapper and original."""

import os

import numpy as np
import torch
import torchaudio

os.chdir(os.path.dirname(os.path.abspath(__file__)))

from torchfcpe import spawn_bundled_infer_model

# Configuration
SAMPLE_RATE = 16000
HOP_SIZE = 160
WINDOW_SIZE = 1024

# Generate a 523 Hz sine wave (C5)
frequency = 523.25
DURATION = 0.5
t = np.linspace(0, DURATION, int(SAMPLE_RATE * DURATION), dtype=np.float32)
audio_np = np.sin(2 * np.pi * frequency * t)

# Shape for wrapper: (1, samples)
audio_wrapper = torch.from_numpy(audio_np).float().unsqueeze(0)

# Shape for original: (1, samples, 1)
audio_original = torch.from_numpy(audio_np).float().unsqueeze(0).unsqueeze(-1)

print(f"Wrapper input shape: {audio_wrapper.shape}")
print(f"Original input shape: {audio_original.shape}")

# Load model
device = "cpu"
model = spawn_bundled_infer_model(device=device)

# Get mel from original wav2mel
mel_original = model.wav2mel(audio_original, SAMPLE_RATE)
print(f"\nOriginal wav2mel output shape: {mel_original.shape}")
print(
    f"Original mel stats: min={mel_original.min():.4f}, max={mel_original.max():.4f}, mean={mel_original.mean():.4f}"
)

# Get mel from torchaudio (wrapper approach)
mel_transform = torchaudio.transforms.MelSpectrogram(
    sample_rate=SAMPLE_RATE,
    n_fft=WINDOW_SIZE,
    win_length=WINDOW_SIZE,
    hop_length=HOP_SIZE,
    n_mels=128,
    f_min=0.0,
    f_max=8000.0,
    center=True,
    power=1.0,
)
mel_wrapper = mel_transform(audio_wrapper)
log_mel_wrapper = torch.log(torch.clamp(mel_wrapper, min=1e-5))
log_mel_wrapper = log_mel_wrapper.transpose(
    1, 2
)  # (B, Mels, Frames) -> (B, Frames, Mels)

print(f"\nWrapper mel output shape (after transpose): {log_mel_wrapper.shape}")
print(
    f"Wrapper mel stats: min={log_mel_wrapper.min():.4f}, max={log_mel_wrapper.max():.4f}, mean={log_mel_wrapper.mean():.4f}"
)

# Compare shapes
print(f"\nShape comparison:")
print(f"  Original: {mel_original.shape}")
print(f"  Wrapper:  {log_mel_wrapper.shape}")

# Check first few values
print(f"\nFirst frame, first 5 mel bins:")
print(f"  Original: {mel_original[0, 0, :5].tolist()}")
print(f"  Wrapper:  {log_mel_wrapper[0, 0, :5].tolist()}")
