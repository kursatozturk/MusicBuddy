#!/usr/bin/env python3
"""
Spectral Flux Onset Detection ONNX Model.

Detects note onsets (attacks) using spectral flux - measures how much
the frequency spectrum changes between consecutive frames.
"""

import os

import numpy as np
import torch
import torch.nn as nn
import torch.nn.functional as F

os.chdir(os.path.dirname(os.path.abspath(__file__)))

# Configuration
SAMPLE_RATE = 16000
HOP_SIZE = 160  # Same as FCPE for alignment
N_FFT = 1024
WIN_SIZE = 1024


class SpectralFluxOnsetDetector(nn.Module):
    """
    ONNX-exportable spectral flux onset detector.

    Returns per-frame onset strength values. Higher values indicate
    likely note onsets (attacks).
    """

    def __init__(self):
        super().__init__()
        self.register_buffer("hann_window", torch.hann_window(WIN_SIZE))

    def forward(self, audio):
        """
        Args:
            audio: (batch, samples) audio waveform
        Returns:
            onset_strength: (batch, frames) onset strength per frame
        """
        batch_size = audio.shape[0]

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
            center=False,
            return_complex=True,
        )

        # Magnitude spectrum: (batch, n_fft//2+1, frames)
        mag = torch.abs(spec)

        # Compute spectral flux: difference between consecutive frames
        # Shift and compute difference
        mag_prev = F.pad(mag[:, :, :-1], (1, 0), mode="constant", value=0)
        flux = mag - mag_prev

        # Half-wave rectification: only keep increases (attacks, not decays)
        flux_rectified = F.relu(flux)

        # Sum across frequency bins to get onset strength per frame
        # (batch, frames)
        onset_strength = flux_rectified.sum(dim=1)

        # Normalize by number of frequency bins
        onset_strength = onset_strength / (N_FFT // 2 + 1)

        return onset_strength


class CombinedPitchOnset(nn.Module):
    """
    Combined model that outputs both pitch probabilities and onset strength.
    Shares the STFT computation for efficiency.
    """

    def __init__(self, fcpe_backbone, mel_basis):
        super().__init__()
        self.backbone = fcpe_backbone
        self.register_buffer("mel_basis", mel_basis)
        self.register_buffer("hann_window", torch.hann_window(WIN_SIZE))

    def forward(self, audio):
        """
        Args:
            audio: (batch, samples) audio waveform
        Returns:
            pitch_probs: (batch, frames, 360) pitch probabilities
            onset_strength: (batch, frames) onset strength
        """
        # Pad audio
        pad_size = N_FFT // 2
        audio_padded = F.pad(audio, (pad_size, pad_size), mode="reflect")

        # Shared STFT computation
        spec = torch.stft(
            audio_padded,
            n_fft=N_FFT,
            hop_length=HOP_SIZE,
            win_length=WIN_SIZE,
            window=self.hann_window,
            center=False,
            return_complex=True,
        )

        # Magnitude spectrum
        mag = torch.sqrt(spec.real.pow(2) + spec.imag.pow(2) + 1e-9)

        # === Onset Detection Branch ===
        mag_prev = F.pad(mag[:, :, :-1], (1, 0), mode="constant", value=0)
        flux = F.relu(mag - mag_prev)
        onset_strength = flux.sum(dim=1) / (N_FFT // 2 + 1)

        # === Pitch Detection Branch ===
        # Mel spectrogram
        mel = torch.matmul(self.mel_basis, mag)
        log_mel = torch.log(torch.clamp(mel, min=1e-5))
        log_mel = log_mel.transpose(1, 2)  # (batch, frames, mels)

        # FCPE backbone
        pitch_probs = self.backbone(log_mel)

        return pitch_probs, onset_strength


def test_onset_detector():
    """Test the onset detector with a simple signal."""
    print("Testing SpectralFluxOnsetDetector...")

    detector = SpectralFluxOnsetDetector()
    detector.eval()

    # Create test signal: silence, then a sudden note
    duration = 0.5
    t = np.linspace(0, duration, int(SAMPLE_RATE * duration), dtype=np.float32)

    # First half silence, second half 440Hz sine
    audio = np.zeros_like(t)
    onset_sample = len(t) // 2
    audio[onset_sample:] = 0.5 * np.sin(2 * np.pi * 440 * t[onset_sample:])

    audio_tensor = torch.from_numpy(audio).float().unsqueeze(0)

    with torch.no_grad():
        onset_strength = detector(audio_tensor)

    print(f"Input shape: {audio_tensor.shape}")
    print(f"Output shape: {onset_strength.shape}")

    # Find the peak (should be around the onset)
    onset_np = onset_strength.numpy()[0]
    peak_frame = np.argmax(onset_np)
    expected_frame = onset_sample // HOP_SIZE

    print(f"Peak onset frame: {peak_frame}, expected ~{expected_frame}")
    print(f"Onset strength at peak: {onset_np[peak_frame]:.4f}")
    print(
        f"Onset strength before: {onset_np[max(0, peak_frame - 5) : peak_frame].mean():.4f}"
    )

    return detector


def export_standalone_onset():
    """Export standalone onset detector to ONNX."""
    print("\n=== Exporting Standalone Onset Detector ===")

    detector = SpectralFluxOnsetDetector()
    detector.eval()

    dummy_input = torch.randn(1, 8000)

    torch.onnx.export(
        detector,
        dummy_input,
        "onset_detector.onnx",
        opset_version=17,
        input_names=["audio"],
        output_names=["onset_strength"],
        dynamic_axes={"audio": {1: "num_samples"}, "onset_strength": {1: "num_frames"}},
    )
    print("Saved: onset_detector.onnx")


def export_combined_model():
    """Export combined pitch + onset model to ONNX."""
    print("\n=== Exporting Combined Pitch + Onset Model ===")

    import librosa
    from torchfcpe import spawn_bundled_infer_model

    # Load FCPE
    print("Loading FCPE model...")
    bundled_model = spawn_bundled_infer_model(device="cpu")

    # Create mel basis
    mel_basis = librosa.filters.mel(
        sr=SAMPLE_RATE, n_fft=N_FFT, n_mels=128, fmin=0, fmax=8000
    )
    mel_basis_tensor = torch.from_numpy(mel_basis).float()

    # Create combined model
    combined = CombinedPitchOnset(bundled_model.model, mel_basis_tensor)
    combined.eval()

    # Test
    print("Testing combined model...")
    frequency = 523.25
    duration = 0.5
    t = np.linspace(0, duration, int(SAMPLE_RATE * duration), dtype=np.float32)
    audio_np = np.sin(2 * np.pi * frequency * t)
    test_input = torch.from_numpy(audio_np).float().unsqueeze(0)

    with torch.no_grad():
        pitch_probs, onset_strength = combined(test_input)

    print(f"Pitch output shape: {pitch_probs.shape}")
    print(f"Onset output shape: {onset_strength.shape}")

    # Decode pitch
    f0_min, f0_max, out_dims = 32.70, 1975.5, 360
    cent_min = 1200.0 * np.log2(f0_min / 10.0)
    cent_max = 1200.0 * np.log2(f0_max / 10.0)
    cent_table = np.linspace(cent_min, cent_max, out_dims)

    frame = pitch_probs.numpy()[0, 25, :]  # Middle frame
    argmax_bin = np.argmax(frame)
    hz = 10.0 * (2.0 ** (cent_table[argmax_bin] / 1200.0))
    print(f"Detected pitch: {hz:.1f} Hz (expected {frequency} Hz)")

    # Export
    print("Exporting to ONNX...")
    dummy_input = torch.randn(1, 8000)

    torch.onnx.export(
        combined,
        dummy_input,
        "fcpe_with_onset.onnx",
        opset_version=17,
        input_names=["audio"],
        output_names=["pitch_probs", "onset_strength"],
        dynamic_axes={
            "audio": {1: "num_samples"},
            "pitch_probs": {1: "num_frames"},
            "onset_strength": {1: "num_frames"},
        },
    )
    print("Saved: fcpe_with_onset.onnx")


if __name__ == "__main__":
    # Test onset detector
    test_onset_detector()

    # Export standalone onset detector
    export_standalone_onset()

    # Export combined model
    export_combined_model()
