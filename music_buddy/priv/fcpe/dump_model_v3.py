#!/usr/bin/env python3
"""
Export FCPE model to ONNX with custom mel extractor matching torchfcpe.
"""

import os

import librosa
import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

os.chdir(os.path.dirname(os.path.abspath(__file__)))

from torchfcpe import spawn_bundled_infer_model

# Configuration - must match torchfcpe defaults
SAMPLE_RATE = 16000
HOP_SIZE = 160
N_FFT = 1024
WIN_SIZE = 1024
N_MELS = 128
F_MIN = 0
F_MAX = 8000
CLIP_VAL = 1e-5


class CustomMelExtractor(nn.Module):
    """
    Custom mel extractor that matches torchfcpe's output but is ONNX-exportable.
    """

    def __init__(self):
        super().__init__()

        # Create mel filterbank using librosa (same as torchfcpe)
        mel_basis = librosa.filters.mel(
            sr=SAMPLE_RATE, n_fft=N_FFT, n_mels=N_MELS, fmin=F_MIN, fmax=F_MAX
        )
        self.register_buffer("mel_basis", torch.from_numpy(mel_basis).float())

        # Create hann window
        self.register_buffer("hann_window", torch.hann_window(WIN_SIZE))

    def forward(self, audio):
        """
        Args:
            audio: (batch, samples) audio waveform
        Returns:
            mel: (batch, frames, n_mels) log mel spectrogram
        """
        # Pad audio for center=True behavior
        pad_size = N_FFT // 2
        audio_padded = F.pad(audio, (pad_size, pad_size), mode="reflect")

        # STFT
        spec = torch.stft(
            audio_padded,
            n_fft=N_FFT,
            hop_length=HOP_SIZE,
            win_length=WIN_SIZE,
            window=self.hann_window,
            center=False,  # We already padded
            return_complex=True,
        )

        # Magnitude (not power) - this is what torchfcpe uses
        mag = torch.sqrt(spec.real.pow(2) + spec.imag.pow(2) + 1e-9)

        # Apply mel filterbank: (batch, n_fft//2+1, frames) -> (batch, n_mels, frames)
        mel = torch.matmul(self.mel_basis, mag)

        # Log compression with clipping (matches torchfcpe)
        log_mel = torch.log(torch.clamp(mel, min=CLIP_VAL))

        # Transpose to (batch, frames, n_mels)
        log_mel = log_mel.transpose(1, 2)

        return log_mel


class EndToEndFCPE(nn.Module):
    """End-to-end FCPE model with custom mel extractor."""

    def __init__(self, fcpe_backbone):
        super().__init__()
        self.mel_extractor = CustomMelExtractor()
        self.backbone = fcpe_backbone

    def forward(self, audio_waveform):
        # audio_waveform shape: (batch, samples)
        mel = self.mel_extractor(audio_waveform)
        pitch_prob_matrix = self.backbone(mel)
        return pitch_prob_matrix


print("Loading FCPE model...")
device = "cpu"
bundled_model = spawn_bundled_infer_model(device=device)

# Create wrapper with custom mel extractor
onnx_model = EndToEndFCPE(bundled_model.model)
onnx_model.eval()

# Test with a 523 Hz sine wave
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

# Compare with original
print("\nComparing mel outputs with original wav2mel...")
audio_for_original = test_input.unsqueeze(-1)  # (1, 8000, 1)
with torch.no_grad():
    original_mel = bundled_model.wav2mel(audio_for_original, SAMPLE_RATE)
    custom_mel = onnx_model.mel_extractor(test_input)
print(f"Original mel shape: {original_mel.shape}, mean: {original_mel.mean():.4f}")
print(f"Custom mel shape: {custom_mel.shape}, mean: {custom_mel.mean():.4f}")
print(f"Mel difference (mean abs): {(original_mel - custom_mel).abs().mean():.6f}")

print("\nExporting to ONNX...")
dummy_input = torch.randn(1, 8000)

torch.onnx.export(
    onnx_model,
    dummy_input,
    "fcpe_e2e_v3.onnx",
    opset_version=17,
    input_names=["audio"],
    output_names=["pitch_probs"],
    dynamic_axes={"audio": {1: "num_samples"}, "pitch_probs": {1: "num_frames"}},
)
print("Done! Model saved as 'fcpe_e2e_v3.onnx'")
