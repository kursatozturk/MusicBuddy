from torchfcpe import spawn_bundled_infer_model, spawn_infer_model_from_onnx
import numpy as np
import torch
import librosa
from enum import Enum
from dataclasses import dataclass
from itertools import takewhile
torch.onnx
# Configure device and target hop size
device = 'cpu'  # or 'cuda' if using a GPU
sr = 48000  # Sample rate
hop_size = 80  # Hop size for processing
SAMPLE_RATE = 48000

# Load and preprocess audio
audio, sr = librosa.load('test.wav', sr=sr)
audio = librosa.to_mono(audio)
audio_length = len(audio)
f0_target_length = (audio_length // hop_size) + 1
audio = torch.from_numpy(audio).float().unsqueeze(0).unsqueeze(-1).to(device)

# Load the model
model = spawn_bundled_infer_model(device=device)

# Perform pitch inference
f0 = model.infer(
    audio,
    sr=sr,
    decoder_mode='local_argmax',  # Recommended mode
    threshold=0.006,  # Threshold for V/UV decision
    f0_min=80,  # Minimum pitch
    f0_max=880,  # Maximum pitch
    interp_uv=False,  # Interpolate unvoiced frames
    output_interp_target_length=f0_target_length,  # Interpolate to target length
)

DURATION_THRESHOLD = 5

class Midi(Enum):
    _SILENCE = -1
    C = 0
    C_SHARP = 1
    D = 2
    D_SHARP = 3
    E = 4
    F = 5
    F_SHARP = 6
    G = 7
    G_SHARP = 8
    A = 9
    A_SHARP = 10
    B = 11

@dataclass
class Note:
    midi: Midi
    octave: int

    def __eq__(self, other: 'Note') -> bool:
        return self.midi == other.midi and self.octave == other.octave

    def __sub__(self, other: int) -> int:
        midi = self.midi.value - other
        if midi < 0:
            # Borrow from the previous octave
            return Note(Midi(midi + 12), self.octave - 1)
        return Note(Midi(midi), self.octave)

@dataclass
class Score:
    note: Note
    duration: int

    def __str__(self) -> str:
        return f"{self.note.midi.name}{self.note.octave} x {self.duration}"

    def __repr__(self) -> str:
        return self.__str__()

def hz_to_note_name(hz: float | int) -> str | None:
    # Calculate MIDI number
    if hz <=0:
        return Note(Midi._SILENCE, 0)
    midi_num = int(round(12 * np.log2(hz / 440.0) + 69))

    # notes = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B']
    octave = (midi_num // 12) - 1
    note_index = midi_num % 12
    return Note(Midi(note_index), octave) - 3

def convert_to_score(midis: list[Note]) -> Score:
    scores = []
    while True:
        try:
            midi = next(midis)
        except StopIteration:
            break
        duration = len(list(takewhile(lambda x: x == midi, midis)))
        if duration > DURATION_THRESHOLD:
            scores.append(Score(midi, duration + 1))
    return scores


def run_inference(audio: np.ndarray, model) -> Score:
    audio, sr = librosa.load(audio, sr=SAMPLE_RATE)
    audio = librosa.to_mono(audio)
    audio_length = len(audio)
    f0_target_length = (audio_length // hop_size) + 1
    audio = torch.from_numpy(audio).float().unsqueeze(0).unsqueeze(-1).to(device)

    f0 = model.infer(
        audio,
        sr=SAMPLE_RATE,
        decoder_mode='local_argmax',  # Recommended mode
        threshold=0.006,  # Threshold for V/UV decision
        f0_min=80,  # Minimum pitch
        f0_max=880,  # Maximum pitch
        interp_uv=False,  # Interpolate unvoiced frames
        output_interp_target_length=f0_target_length,  # Interpolate to target length
    )
    midis = filter(lambda x: x is not None, map(hz_to_note_name, f0.flatten().tolist()))
    scores = convert_to_score(midis)
    return scores
#midis = filter(lambda x: x is not None, map(hz_to_note_name, f0.flatten().tolist()))
#scores = convert_to_score(midis)
#print(scores)
#print('Total duration: ', sum(map(lambda x: x.duration, scores)))

pre_trained_model_scores = run_inference('test.wav', model)

model = spawn_infer_model_from_onnx('fcpe_e2e.onnx', device=device)
new_model_scores = run_inference('test.wav', model)

print(pre_trained_model_scores)
print(new_model_scores)
