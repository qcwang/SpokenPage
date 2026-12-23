"""No Metal device, model weights, microphone or network required."""
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
import wave
import numpy as np

import worker


def wav(file, data):
    with wave.open(file, "wb") as stream:
        stream.setparams((1, 2, 16000, 0, "NONE", ""))
        stream.writeframes(data)


class WorkerTests(unittest.TestCase):
    def test_chunks_have_no_missing_or_repeated_samples(self):
        original = np.random.default_rng(50).integers(-32768, 32767, worker.RATE * 181, dtype="<i2")
        original[40 * worker.RATE:41 * worker.RATE] = 0
        audio = io.BytesIO()
        wav(audio, original.tobytes())
        audio.seek(0)
        with wave.open(audio) as f:
            chunks = list(worker.slices(f))
        self.assertTrue(40 <= chunks[0][1] / worker.RATE <= 41)
        self.assertEqual(chunks[-1][1], len(original))
        converted = np.concatenate([frame for frame, _, _ in chunks])
        np.testing.assert_array_equal(converted * 32768, original)

    def test_silent_audio(self):
        with tempfile.TemporaryDirectory() as tmp:
            filename = str(Path(tmp) / "silent.wav")
            wav(filename, bytes(32000))
            with self.assertRaisesRegex(worker.JobError, "未检测到语音"):
                worker.transcribe(filename, "not-needed")

    def test_token_budget_and_completeness(self):
        class Tokenizer:
            encode = staticmethod(lambda text: list(text))
        text = ("请保留复核结果。" + "很长的一个没有标点的句子" * 8) * 50
        chunks = worker.split_text(text, Tokenizer, budget=75)
        self.assertEqual("".join(chunks), text)
        self.assertTrue(all(len(chunk) <= 75 for chunk in chunks))

    def test_minutes_validate_and_merge(self):
        data = json.dumps({"待办事项": [{"事项": "提交报告", "证据": "下周提交报告", "负责人": "老赵", "期限": "下周"}]})
        source = "下周提交报告"
        result = worker.render_minutes([data, data], [source, source])
        self.assertEqual(result, "待办事项\n- 提交报告（负责人：未提及，期限：下周）")
        for broken in ["{}", "[]", '{"待办事项": ["任务"]}', '{"讨论要点":']:
            with self.assertRaises(worker.JobError):
                worker.render_minutes([broken], ["测试"])

    def test_unresolved_question_does_not_become_a_task(self):
        source = "要不要加一段音乐还没有决定。小李负责确认是否有场地。"
        data = json.dumps({"待办事项": [
            {"事项": "决定是否加音乐", "证据": "要不要加一段音乐还没有决定"},
            {"事项": "购买音响", "证据": "购买音响"},
            {"事项": "确认场地", "证据": "小李负责确认是否有场地", "负责人": "小李"}],
            "待确认问题": ["是否加音乐"]})
        result = worker.render_minutes([data], [source])
        self.assertEqual(result, "待办事项\n- 确认场地（负责人：小李，期限：未提及）\n\n待确认问题\n- 是否加音乐")

    def test_failure_protocol(self):
        for request in [{"action":"polish","text":"   "},{"action":"transcribe","audio":"/missing"},
                        {"action":"minutes","text":"保密内容","models":"/missing"},{}]:
            proc = subprocess.run([sys.executable, "-I", worker.__file__],
                                  input=json.dumps(request) + "\n", capture_output=True, text=True)
            self.assertNotEqual(proc.returncode, 0)
            self.assertNotIn("保密内容", proc.stdout + proc.stderr)
            self.assertIn("error", json.loads(proc.stdout.splitlines()[-1]))


if __name__ == "__main__":
    unittest.main()
