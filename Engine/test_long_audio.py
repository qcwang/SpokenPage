"""Long-recording recovery without loading Metal or private audio."""
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch
import tempfile
import unittest
import wave

import numpy as np
import worker

RATE = worker.RATE


def result(text, tokens=10):
    return SimpleNamespace(text=text, generation_tokens=tokens)


class LongAudioTests(unittest.TestCase):
    def setUp(self):
        status = patch.object(worker, "send")
        self.send = status.start()
        self.addCleanup(status.stop)

    def run_audio(self, pcm, model, turns=None, count=1):
        with tempfile.TemporaryDirectory() as folder:
            path = str(Path(folder) / "test.wav")
            with wave.open(path, "wb") as source:
                source.setparams((1, 2, RATE, 0, "NONE", ""))
                source.writeframes(pcm.astype("<i2").tobytes())
            with patch.object(worker, "load_asr", return_value=model) as load, \
                    patch.object(worker.speakers, "detect", return_value=turns) as detect:
                text = worker.transcribe(path, "test", count)
                load.assert_called_once()
                self.assertEqual(detect.call_count, int(count != 1))
                return text

    def test_recursive_retry_preserves_every_frame_and_discards_partial_output(self):
        pcm = np.random.default_rng(19).integers(-2000, 2000, RATE * 113 + 73, dtype="<i2")
        recovered = []

        def decode(audio, max_tokens, verbose):
            if len(audio) > RATE * 11:
                return result("截断的文字", max_tokens)
            recovered.append(audio)
            return result(str(len(recovered)))

        text = self.run_audio(pcm, SimpleNamespace(generate=decode))
        self.assertEqual(text.splitlines(), [str(i+1) for i in range(len(recovered))])
        np.testing.assert_array_equal(np.concatenate(recovered) * 32768, pcm)

    def test_retry_only_middle_turn_and_restore_identity(self):
        turns = [(0, RATE*2, 7), (RATE*2, RATE*12, 9), (RATE*12, RATE*14, 7)]
        pcm = np.repeat([300, 500, 900], [RATE*2, RATE*10, RATE*2])
        calls = []

        def decode(audio, max_tokens, verbose):
            calls.append(round(audio[0] * 32768))
            return [result("开头"), result("不完整", max_tokens), result("前半句"),
                    result("后半句"), result("结尾")][len(calls)-1]

        text = self.run_audio(pcm, SimpleNamespace(generate=decode), turns, 2)
        self.assertEqual(calls, [300, 500, 500, 500, 900])
        self.assertEqual(text, "说话人A：开头\n\n说话人B：前半句后半句\n\n说话人A：结尾")

    def test_split_prefers_pause_near_center(self):
        audio = np.ones(RATE * 20)
        audio[RATE*9:RATE*9+RATE//20] = 0
        self.assertEqual(worker.quiet_split(audio), RATE*9+RATE//40)

    def test_loop_on_short_turn_changes_decoder(self):
        def decode(audio, max_tokens, verbose, repetition_penalty=None):
            self.assertEqual(len(audio), RATE)
            return result("恢复") if repetition_penalty else result("重复" * 60, 120)

        text = self.run_audio(np.full(RATE//3, 300), SimpleNamespace(generate=decode))
        self.assertEqual(text, "恢复")

    def test_failed_short_interval_has_absolute_time_and_later_speech_survives(self):
        turns = [(0, RATE, 0), (RATE, RATE*2, 1), (RATE*2, RATE*3, 0)]
        pcm = np.repeat([100, 200, 300], RATE)

        def decode(audio, max_tokens, **options):
            if audio[0] * 32768 == 200:
                return result("截断", max_tokens)
            return result("前" if audio[0] * 32768 == 100 else "后")

        text = self.run_audio(pcm, SimpleNamespace(generate=decode), turns, 0)
        self.assertEqual(text, "说话人A：前\n\n说话人B：【转写待核对 00:00:01–00:00:02】\n\n说话人A：后")
        self.assertEqual(worker.timestamp(RATE * 7505), "02:05:05")
        self.assertEqual(worker.timestamp(RATE * 7505 + 1, round_up=True), "02:05:06")

    def test_no_usable_output_is_not_success(self):
        def decode(audio, max_tokens, **options):
            return result("截断", max_tokens)

        with self.assertRaisesRegex(worker.JobError, "未识别出有效语音"):
            self.run_audio(np.ones(RATE*4) * 900, SimpleNamespace(generate=decode))


if __name__ == "__main__":
    unittest.main()
