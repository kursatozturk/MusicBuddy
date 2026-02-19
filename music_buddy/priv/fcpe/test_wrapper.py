#!/usr/bin/env python3
"""Test the EndToEndFCPE wrapper before ONNX export."""

import os

import numpy as np
import torch
import torch.nn as nn
import torchaudio

os.chdir(os.path.dirname(os.path.abspath(__file__)))

from torchfcpe import spawn_bundled_infer_model

# Configuration matching the ONNX export
SAMPLE_RATE = 16000
HOP_SIZE = 160
WINDOW_SIZE = 1024


class EndToEndFCPE(nn.Module):
    def __init__(self, fcpe_model):
        super().__init__()
        self.backbone = fcpe_model
        self.mel_transform = torchaudio.transforms.MelSpectrogram(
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

    def forward(self, audio_waveform):
        mel = self.mel_transform(audio_waveform)
        log_mel = torch.log(torch.clamp(mel, min=1e-5))
        log_mel = log_mel.transpose(1, 2)
        pitch_prob_matrix = self.backbone(log_mel)
        return pitch_prob_matrix


# Generate a 523 Hz sine wave (C5)
frequency = 523.25
DURATION = 0.5
t = np.linspace(0, DURATION, int(SAMPLE_RATE * DURATION), dtype=np.float32)
audio_np = np.sin(2 * np.pi * frequency * t)
audio = torch.from_numpy(audio_np).float().unsqueeze(0)  # Shape: (1, 8000)

print(f"Generated {frequency} Hz sine wave: shape {audio.shape}")

# Load model
device = "cpu"
bundled_model = spawn_bundled_infer_model(device=device)
model_logic = bundled_model.model
model_logic.eval()

# Wrap
wrapper = EndToEndFCPE(model_logic)
wrapper.eval()

# Run inference
with torch.no_grad():
    pitch_probs = wrapper(audio)

print(f"Output shape: {pitch_probs.shape}")

# Decode
f0_min = 32.70
f0_max = 1975.5
out_dims = 360
cent_min = 1200.0 * np.log2(f0_min / 10.0)
cent_max = 1200.0 * np.log2(f0_max / 10.0)
cent_table = np.linspace(cent_min, cent_max, out_dims)

pitch_probs_np = pitch_probs.numpy()
for frame_idx in range(min(5, pitch_probs_np.shape[1])):
    frame = pitch_probs_np[0, frame_idx, :]
    argmax_bin = np.argmax(frame)
    max_prob = frame[argmax_bin]
    cents = cent_table[argmax_bin]
    hz = 10.0 * (2.0 ** (cents / 1200.0))
    print(
        f"Frame {frame_idx}: argmax bin={argmax_bin}, prob={max_prob:.3f}, hz={hz:.1f}"
    )
