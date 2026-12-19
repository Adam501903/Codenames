"""Synthesizes the game's sounds, without any samples. Run: python3 tool/generate_sounds.py"""
import math
import random
import struct
import wave
from pathlib import Path

RATE = 44100
OUT = Path(__file__).resolve().parent.parent / 'assets' / 'codenames'


def tone(pitch, seconds, decay, partials=((1, 1.0), (2, 0.35), (3, 0.12))):
    return [
        min(1, i / RATE / 0.004) * sum(gain * math.sin(2 * math.pi * pitch * k * i / RATE) for k, gain in partials) * math.exp(-i / RATE / decay)
        for i in range(int(seconds * RATE))
    ]


def tick(rng, gain):
    return [gain * (rng.uniform(-1, 1) * 0.5 + math.sin(2 * math.pi * 1500 * i / RATE)) * math.exp(-i / RATE / 0.005) for i in range(int(0.03 * RATE))]


def mix(parts):
    out = [0.0] * max(int(at * RATE) + len(samples) for at, samples in parts)
    for at, samples in parts:
        for i, value in enumerate(samples):
            out[int(at * RATE) + i] += value
    return out


def save(name, samples):
    scale = 0.65 * 32767 / max(abs(value) for value in samples)
    with wave.open(str(OUT / name), 'wb') as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(RATE)
        file.writeframes(b''.join(struct.pack('<h', round(value * scale)) for value in samples))


rng = random.Random(7)
save('clue.wav', mix([(0, tone(587.33, 0.4, 0.14)), (0.1, tone(880, 0.5, 0.18))]))
save('hit.wav', mix([(0, tick(rng, 0.6)), (0.04, tone(659.25, 0.4, 0.14)), (0.12, tone(987.77, 0.5, 0.18))]))
save('miss.wav', mix([(0, tone(311.13, 0.4, 0.16)), (0.17, tone(233.08, 0.6, 0.24))]))
save('assassin.wav', mix([(0.22 * step, tone(pitch, 1.2, 0.45)) for step, pitch in enumerate([185, 130.81, 92.5])]))
save('win.wav', mix([(0.1 * step, tone(pitch, 0.6, 0.22)) for step, pitch in enumerate([523.25, 659.25, 783.99, 1046.5])]))
# A blow, the crack, and glass falling on the floor.
splinters = [(0.04 + 1.3 * rng.random() ** 1.6, [value * rng.uniform(0.1, 0.4) for value in tone(rng.uniform(2200, 6500), 0.3, 0.05)]) for _ in range(45)]
save('shatter.wav', mix([(0, tone(70, 0.5, 0.12)), (0, [rng.uniform(-1, 1) * math.exp(-i / RATE / 0.07) for i in range(int(0.4 * RATE))]), *splinters]))
