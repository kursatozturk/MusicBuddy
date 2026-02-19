#!/usr/bin/env python3
"""Test the original torchfcpe model with a known frequency sine wave."""

import os

import numpy as np
import torch

os.chdir(os.path.dirname(os.path.abspath(__file__)))

from torchfcpe import spawn_bundled_infer_model

# Configuration
SAMPLE_RATE = 16000
DURATION = 0.5  # seconds

# Generate a 523 Hz sine wave (C5)
frequency = 523.25  # C5
t = np.linspace(0, DURATION, int(SAMPLE_RATE * DURATION), dtype=np.float32)
audio_np = np.sin(2 * np.pi * frequency * t)

print(f"Generated {frequency} Hz sine wave: shape {audio_np.shape}")

# Convert to torch tensor with shape expected by torchfcpe: (batch, samples, 1)
audio = torch.from_numpy(audio_np).float().unsqueeze(0).unsqueeze(-1)
print(f"Tensor shape for torchfcpe: {audio.shape}")

# Load the original model
device = "cpu"
model = spawn_bundled_infer_model(device=device)

# Run inference
f0 = model.infer(
    audio,
    sr=SAMPLE_RATE,
    decoder_mode="local_argmax",
    threshold=0.006,
    f0_min=32.70,
    f0_max=1975.5,
    interp_uv=False,
)

print(f"Output shape: {f0.shape}")
print(f"First 10 f0 values: {f0.flatten()[:10].tolist()}")
print(f"Mean f0 (non-zero): {f0[f0 > 0].mean().item():.1f} Hz")
