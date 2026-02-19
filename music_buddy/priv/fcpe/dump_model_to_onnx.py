import torch
import torch.nn as nn
import torchaudio
from torchfcpe import spawn_bundled_infer_model

# --- CONFIGURATION (Match these to your desired settings) ---
# 16000 is the standard for most speech/singing models
SAMPLE_RATE = 16000
# 160 samples = 10ms latency updates.
HOP_SIZE = 160
# 1024 is standard for the FFT window
WINDOW_SIZE = 1024
# ------------------------------------------------------------

class EndToEndFCPE(nn.Module):
    def __init__(self, fcpe_model):
        super().__init__()
        self.backbone = fcpe_model

        # Hardcoding the preprocessing into the ONNX model
        self.mel_transform = torchaudio.transforms.MelSpectrogram(
            sample_rate=SAMPLE_RATE,
            n_fft=WINDOW_SIZE,
            win_length=WINDOW_SIZE,
            hop_length=HOP_SIZE,
            n_mels=128,
            f_min=0.0,
            f_max=8000.0,
            center=True, # Keeps output aligned with input time
            power=1.0
        )

    def forward(self, audio_waveform):
        # 1. Mel Spectrogram
        mel = self.mel_transform(audio_waveform)

        # 2. Log compression
        log_mel = torch.log(torch.clamp(mel, min=1e-5))

        # 3. Transpose (Batch, Mels, Frames) -> (Batch, Frames, Mels)
        # Note: Check your specific torchfcpe version.
        # Some versions expect (B, Mels, Frames), others (B, Frames, Mels).
        # The line below assumes the model expects (B, Frames, Mels).
        log_mel = log_mel.transpose(1, 2)

        # 4. Inference
        # We also pass the f0_target_length logic implicitly by letting
        # the model process whatever number of frames the Mel transform produced.
        pitch_prob_matrix = self.backbone(log_mel)

        return pitch_prob_matrix

# 1. Load Model
print(f"Loading FCPE model...")
device = 'cpu'
bundled_model = spawn_bundled_infer_model(device=device)
model_logic = bundled_model.model
model_logic.eval()

# 2. Wrap and Configure
onnx_model = EndToEndFCPE(model_logic)

# 3. Create Dummy Input
# We use a length equal to ONE window to test, but define dynamic axes later
dummy_input = torch.randn(1, WINDOW_SIZE)

# 4. Export
print(f"Exporting to ONNX (SR={SAMPLE_RATE}, Hop={HOP_SIZE})...")
torch.onnx.export(
    onnx_model,
    dummy_input,
    "fcpe_e2e.onnx",
    opset_version=17, # Required for STFT
    dynamo=True,
    input_names=['audio'],
    output_names=['pitch_probs'],
    dynamic_axes={
        'audio': {1: 'num_samples'},
        'pitch_probs': {1: 'num_frames'}
    }
)
print("Done! Model saved as 'fcpe_e2e.onnx'")
