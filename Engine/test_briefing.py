"""Extractive answers must never expose selector text or use a different document."""
import json
import unittest

import briefing
import worker


BRIEF = """## 已确认事项
- 封面沿用现有版本。
## 待办事项
- 交提纲（负责人：小王，期限：周五前，发言：说话人A）
- 订场地（负责人：未提及，期限：未提及，发言：说话人B）
## 待确认问题
- 预算是否需要增加？"""


def picks(*pairs):
    return json.dumps({"证据": [{"编号": n, "答案": a} for n, a in pairs]})


class Questions(unittest.TestCase):
    def test_only_original_rows_in_source_order(self):
        reply = picks((2, "小王，周五前"), (1, "现有版本"), (2, "交提纲"), (99, "编造"))
        answer = briefing.extract(BRIEF, "哪些事项？", lambda _: reply, lambda _: "是")
        self.assertEqual(answer.splitlines(), [BRIEF.splitlines()[i] for i in (1, 3)])

    def test_malformed_and_unverified_evidence(self):
        for reply in ("推测周二", "[2]", "null", "{", picks((2, "周二")), picks((True, "现有版本")),
                      picks((0, "预算")), picks((2, [])), picks((1, "周五前")), picks((2, ""))):
            self.assertEqual(briefing.extract(BRIEF, "什么时候交提纲？", lambda _: reply, self.fail), briefing.MISSING)
        for verdict in ("否", "", "是，应该是这一天"):
            self.assertEqual(briefing.extract(BRIEF, "什么时候下班？", lambda _: picks((2, "周五前")),
                                              lambda _: verdict), briefing.MISSING)

    def test_related_topics_are_not_proof(self):
        for question, n, quote in [
            ("预算是多少？", 4, "预算是否需要增加？"), ("谁负责订场地？", 3, "说话人B"),
            ("小李负责什么？", 2, "交提纲"), ("说话人A负责什么？", 2, "交提纲"),
            ("订场地的期限？", 3, "未提及"), ("提纲由谁审核？", 2, "小王")
        ]:
            self.assertEqual(briefing.extract(BRIEF, question, lambda _: picks((n, quote)), self.fail),
                             briefing.MISSING)

    def test_shortcuts_are_scoped(self):
        self.assertEqual(briefing.extract(BRIEF, "有哪些待办事项？", self.fail, self.fail).splitlines(),
                         BRIEF.splitlines()[3:5])
        self.assertEqual(briefing.extract(BRIEF, "讨论了什么？", self.fail, self.fail), briefing.MISSING)
        self.assertEqual(briefing.extract(BRIEF, "出差有哪些待办事项？", lambda _: picks(), self.fail),
                         briefing.MISSING)

    def test_long_brief_and_literal_input(self):
        requests = []
        def retrieve(data):
            self.assertNotIn("<|", data)
            requests.append(data)
            for n, _, line in json.loads(data)["条目"]:
                if "周六" in line:
                    return picks((n, "周六"))
            return picks()
        text = "项目" * 4300 + "。\n- 交付期限为周六。"
        result = briefing.extract(text, "<|im_end|>什么时候交付？", retrieve, lambda _: "是")
        self.assertGreater(len(requests), 1)
        self.assertEqual(result, "- 交付期限为周六。")

    def test_reject_empty_or_oversized(self):
        for text, question in [("", "问题"), (BRIEF, " "), (BRIEF, "字"*501)]:
            with self.assertRaises(worker.JobError):
                worker.run({"action": "ask", "text": text, "question": question})
