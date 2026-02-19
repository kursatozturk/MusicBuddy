#!/usr/bin/env python3
"""
Export FCPE model to ONNX using the original wav2mel transform.
"""

import os

import torch
import torch.nn as nn

os.chdir(os.path.dirname(os.path.abspath(__file__)))

from torchfcpe import spawn_bundled_infer_model

# Configuration
SAMPLE_RATE = 16000
HOP_SIZE = 160
WINDOW_SIZE = 1024


class EndToEndFCPE(nn.Module):
    """Wrapper that uses the original wav2mel from torchfcpe."""

    def __init__(self, bundled_model):
        super().__init__()
        self.wav2mel = bundled_model.wav2mel
        self.backbone = bundled_model.model
        self.sr = SAMPLE_RATE

    def forward(self, audio_waveform):
        # audio_waveform shape: (batch, samples)
        # wav2mel expects: (batch, samples, 1)
        audio = audio_waveform.unsqueeze(-1)

        # Use original wav2mel
        mel = self.wav2mel(audio, self.sr)

        # mel shape: (batch, frames, mels)
        # backbone expects this shape
        pitch_prob_matrix = self.backbone(mel)

        return pitch_prob_matrix


print("Loading FCPE model...")
device = "cpu"
bundled_model = spawn_bundled_infer_model(device=device)

# Create wrapper
onnx_model = EndToEndFCPE(bundled_model)
onnx_model.eval()

# Test with a 523 Hz sine wave first
import numpy as np

frequency = 523.25
DURATION = 0.5
t = np.linspace(0, DURATION, int(SAMPLE_RATE * DURATION), dtype=np.float32)
audio_np = np.sin(2 * np.pi * frequency * t)
test_input = torch.from_numpy(audio_np).float().unsqueeze(0)

print(f"Testing with {frequency} Hz sine wave, shape {test_input.shape}")
with torch.no_grad():
    output = onnx_model(test_input)
print(f"Output shape: {output.shape}")

# Decode first few frames
f0_min = 32.70
f0_max = 1975.5
out_dims = 360
cent_min = 1200.0 * np.log2(f0_min / 10.0)
cent_max = 1200.0 * np.log2(f0_max / 10.0)
cent_table = np.linspace(cent_min, cent_max, out_dims)

output_np = output.numpy()
for frame_idx in range(min(5, output_np.shape[1])):
    frame = output_np[0, frame_idx, :]
    argmax_bin = np.argmax(frame)
    cents = cent_table[argmax_bin]
    hz = 10.0 * (2.0 ** (cents / 1200.0))
    print(f"Frame {frame_idx}: bin={argmax_bin}, hz={hz:.1f}")

print("\nExporting to ONNX (legacy mode)...")
dummy_input = torch.randn(1, 8000)  # Use larger input for better tracing

torch.onnx.export(
    onnx_model,
    dummy_input,
    "fcpe_e2e_v2.onnx",
    opset_version=14,  # Lower opset for better compatibility
    input_names=["audio"],
    output_names=["pitch_probs"],
    dynamic_axes={"audio": {1: "num_samples"}, "pitch_probs": {1: "num_frames"}},
    do_constant_folding=True,
)
print("Done! Model saved as 'fcpe_e2e_v2.onnx'")
