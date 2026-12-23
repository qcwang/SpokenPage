"""Repeat speakers in a new order, changing level, room response and noise.

Run with the unmodified public 0-four-speakers-zh.wav as input.
"""
import io
from pathlib import Path
import sys
import wave

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Engine"))
import speakers


def remix(path, sequence):
    with wave.open(str(path)) as f:
        assert (f.getnchannels(), f.getsampwidth(), f.getframerate()) == (1, 2, speakers.RATE)
        samples = np.frombuffer(f.readframes(f.getnframes()), "<i2").astype("float32")
    # Each speaker has at least two different source utterances.
    clips = {"A": [(.15, 6.9), (22., 25.), (52.4, 54.8)], "B": [(7, 10.9), (11.2, 13.6)],
             "C": [(13.8, 17.2), (48., 50.7)], "D": [(27.5, 31.6), (33.5, 38.)]}
    rng = np.random.default_rng(121)
    parts, centers = [], []
    length = 0
    for i, person in enumerate(sequence):
        choices = clips[person]
        left, right = choices[sequence[:i].count(person) % len(choices)]
        part = samples[round(left*speakers.RATE):round(right*speakers.RATE)].copy()
        if i % 3 == 1:
            part[1600:] += part[:-1600] * .32
        if i % 4 == 2:
            part *= .42
        if i % 5 == 3:
            part = np.convolve(part, np.ones(6)/6., mode="same")
        part += rng.normal(0, np.std(part) * (.14 if i % 2 else .035), len(part))
        centers.append(length + len(part)//2)
        parts.extend((part, np.zeros(6400)))
        length += len(part) + 6400
    audio = io.BytesIO()
    with wave.open(audio, "wb") as f:
        f.setparams((1, 2, speakers.RATE, 0, "NONE", ""))
        f.writeframes(np.clip(np.concatenate(parts), -32768, 32767).astype("<i2").tobytes())
    audio.seek(0)
    return audio, centers


def check(path, sequence, count):
    audio, centers = remix(path, sequence)
    with wave.open(audio) as source:
        turns = speakers.detect(source, count, lambda _: None, Path("Engine/Speakers").resolve())
    mapping = {}
    actual = ""
    for center in centers:
        speaker = next((s for a, b, s in turns if a <= center < b), None)
        assert speaker is not None, center
        actual += mapping.setdefault(speaker, chr(65 + len(mapping)))
    print("requested", count or "auto", "expected", sequence, "actual", actual, flush=True)
    assert actual == sequence
    assert len({s for _, _, s in turns}) == len(set(sequence))
    assert "".join(mapping[s] for _, _, s in turns) == sequence, turns


if __name__ == "__main__":
    for sequence in ("ABACDBACDABCABDCABACBACD", "ABABABABAB", "ABCACBABACBC"):
        check(sys.argv[1], sequence, 0)
    check(sys.argv[1], "ABACDBACDABCABDCABACBACD", 4)
