"""Offline regression tests for long, incomplete or looping minutes responses."""
import json
from types import SimpleNamespace
import unittest

import worker


class Tokenizer:
    encode = staticmethod(list)


class MinuteTests(unittest.TestCase):
    def test_complete_object_stops_stream_after_nested_task(self):
        def responses():
            yield SimpleNamespace(text='```json\n{"待办事项":[{"事项":"检查 } 号","证据":"检查"}')
            yield SimpleNamespace(text='],"待确认问题":["结束时间"]}', finish_reason="length")
            self.fail("continued generating after a complete response")

        obj = json.loads(worker.read_minutes(responses()))
        self.assertEqual(obj["待确认问题"], ["结束时间"])
        self.assertEqual(obj["待办事项"][0]["事项"], "检查 } 号")

    def test_repetition_and_truncation(self):
        partial = SimpleNamespace(text='{"讨论要点":["会议内容', finish_reason="length")
        with self.assertRaises(worker.InvalidMinutes):
            worker.read_minutes([partial])

        def repeating():
            yield partial
            for _ in range(127):
                yield SimpleNamespace(text='反复生成相同内容')
            self.fail("did not stop the loop")

        with self.assertRaises(worker.InvalidMinutes):
            worker.read_minutes(repeating())

    def test_retry_only_failed_segment_and_keep_speaker(self):
        text = "说话人A：" + "讨论流程。" * 300 + "\n说话人B：" + "讨论预算。" * 200 + "小陈周五交报告。"
        calls, progress = [], []

        def generate(source, compact):
            calls.append((source, compact))
            if "说话人A" in source:
                return '{"讨论要点":["流程"]}'
            if not compact:
                raise worker.InvalidMinutes("生成过长")
            if "小陈" in source:
                return '{"待办事项":[{"事项":"交报告","证据":"小陈周五交报告","负责人":"小陈","期限":"周五"}]}'
            return '{"讨论要点":["预算"]}'

        result = worker.compose_minutes(text, Tokenizer, generate, progress.append)
        self.assertEqual(sum("说话人A" in s for s, _ in calls), 1)
        retried = [s for s, compact in calls if compact]
        self.assertGreater(len(retried), 1)
        self.assertTrue(all(s.startswith("说话人B：") for s in retried))
        self.assertEqual("".join(s.removeprefix("说话人B：") for s in retried), text.split("说话人B：")[1])
        self.assertTrue(any("重试" in status for status in progress))
        self.assertEqual(result, "讨论要点\n- 流程\n- 预算\n\n待办事项\n- 交报告（负责人：小陈，期限：周五，发言：说话人B）")

    def test_invalid_rows_are_discarded_before_retry(self):
        def generate(source, compact):
            return '{"讨论要点":["有效"]}' if compact else '{"讨论要点":["残留",1]}'

        result = worker.compose_minutes("普通逐字稿。" * 80, Tokenizer, generate, lambda _: None)
        self.assertEqual(result, "讨论要点\n- 有效")

    def test_persistent_failure_never_returns_partial_draft(self):
        calls = []

        def generate(source, compact):
            calls.append(source)
            if "结尾" in source:
                return '{"讨论要点":'
            return '{"讨论要点":["已处理开头"]}'

        with self.assertRaisesRegex(worker.JobError, "第 2 段.*原稿已保留"):
            worker.compose_minutes("长会议。" * 600 + "结尾", Tokenizer, generate, lambda _: None)
        self.assertLessEqual(len(calls), 8)


if __name__ == "__main__":
    unittest.main()
