#!/usr/bin/env python3
"""Test the ONNX model with a known frequency sine wave."""

import os

import numpy as np
import onnxruntime as ort

# Change to script directory
os.chdir(os.path.dirname(os.path.abspath(__file__)))

# Configuration matching the ONNX export
SAMPLE_RATE = 16000
DURATION = 0.5  # seconds

# Generate a 523 Hz sine wave (C5)
frequency = 523.25  # C5
t = np.linspace(0, DURATION, int(SAMPLE_RATE * DURATION), dtype=np.float32)
audio = np.sin(2 * np.pi * frequency * t).reshape(1, -1)

print(f"Generated {frequency} Hz sine wave: shape {audio.shape}")

# Load ONNX model
session = ort.InferenceSession("fcpe_e2e_v3.onnx")

# Run inference
outputs = session.run(None, {"audio": audio})
pitch_probs = outputs[0]

print(f"Output shape: {pitch_probs.shape}")

# Decode the output
# Constants from FCPE
f0_min = 32.70
f0_max = 1975.5
out_dims = 360

cent_min = 1200.0 * np.log2(f0_min / 10.0)
cent_max = 1200.0 * np.log2(f0_max / 10.0)
cent_table = np.linspace(cent_min, cent_max, out_dims)

# Get argmax for each frame
for frame_idx in range(min(5, pitch_probs.shape[1])):
    frame = pitch_probs[0, frame_idx, :]
    argmax_bin = np.argmax(frame)
    max_prob = frame[argmax_bin]

    # Decode to Hz
    cents = cent_table[argmax_bin]
    hz = 10.0 * (2.0 ** (cents / 1200.0))

    print(
        f"Frame {frame_idx}: argmax bin={argmax_bin}, prob={max_prob:.3f}, cents={cents:.1f}, hz={hz:.1f}"
    )
