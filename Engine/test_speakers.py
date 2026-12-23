import unittest

import numpy as np

import speakers
import worker


class SpeakerTests(unittest.TestCase):
    def test_return_with_new_raw_id_and_short_reply(self):
        spans = [(0, 3, 0), (3, 6, 1), (6, 6.3, 2), (6.3, 7.2, 3),
                 (7.2, 10, 0), (10, 13, 4)]
        windows = [(round(a * speakers.RATE), round(b * speakers.RATE), i)
                   for i, (a, b, _) in enumerate(spans)]
        # Both an id change for A and a raw id collision between B and A.
        vectors = np.array([[1, 0], [0, 1], [.96, .28], [0, 1], [.92, .392]])
        for count in (0, 2):
            result = speakers.relink(None, spans, windows, [0, 1, 3, 4, 5], vectors, count)
            turns = list(speakers.ranges(result, 13 * speakers.RATE))
            ids = [s for _, _, s in turns]
            self.assertNotEqual(ids[0], ids[1])
            self.assertEqual(ids, [ids[0], ids[1], ids[0], ids[1], ids[0]])
            self.assertEqual(turns[2][1], round(7.2 * speakers.RATE))

    def test_long_meeting_filters_isolated_outlier(self):
        vectors = np.eye(4)[[0, 1] * 260 + [2] * 8 + [3]]
        durations = np.full(len(vectors), 3.)
        centers = speakers.voice_centers(vectors, durations, 0)
        self.assertEqual(set(centers.argmax(axis=1)), {0, 1, 2})
        self.assertEqual(len(speakers.voice_centers(vectors, durations, 2)), 2)

    def test_long_meeting_matches_windows_outside_clustering_sample(self):
        rng = np.random.default_rng(8)
        for people in (2, 5, 8):
            expected = rng.integers(people, size=1840)
            vectors = np.eye(32)[expected] + rng.normal(scale=.09, size=(len(expected), 32))
            vectors /= np.linalg.norm(vectors, axis=1, keepdims=True)
            centers = speakers.voice_centers(vectors, np.full(len(expected), 3.5), 0)
            self.assertEqual(len(centers), people)
            matched = (vectors @ centers.T).argmax(axis=1)
            np.testing.assert_array_equal(centers.argmax(axis=1)[matched], expected)

    def test_short_conversation_and_single_voice(self):
        vectors = np.eye(2)[[0, 1, 0, 1]]
        centers = speakers.voice_centers(vectors, np.ones(4), 0)
        self.assertEqual(len(centers), 2)
        self.assertEqual(len(speakers.voice_centers(vectors[::2], np.ones(2), 0)), 1)
        self.assertIsNone(speakers.voice_centers(vectors, np.full(4, .5), 0))

    def test_explicit_count_separates_similar_voices(self):
        vectors = np.array([[1, 0], [0, 1], [0, 1], [.8, .6]])
        centers = speakers.voice_centers(vectors, np.full(4, 3.), 2)
        ids = (vectors @ centers.T).argmax(1)
        self.assertNotEqual(ids[0], ids[1])
        self.assertEqual(ids.tolist(), [ids[0], ids[1], ids[1], ids[0]])

    def test_changes_inside_long_span_use_quiet_boundaries(self):
        rate = speakers.RATE
        samples = np.ones(9 * rate, dtype=np.float32)
        for t in (3, 6):
            samples[t*rate:t*rate + rate//20] = 0
        windows = [(t*rate, (t+3)*rate, 0) for t in (0, 3, 6)]
        result = speakers.relink(samples, [(0, 9, 8)], windows, [0, 1, 2],
                                 np.eye(2)[[0, 1, 0]], 0)
        turns = list(speakers.ranges(result, len(samples)))
        self.assertEqual(len(turns), 3)
        self.assertEqual(turns[0][2], turns[2][2])
        self.assertEqual([b for _, b, _ in turns], [3*rate + rate//40, 6*rate + rate//40, 9*rate])
        self.assertEqual(sum(b-a for a, b, _ in turns), len(samples))

    def test_first_appearance_and_return(self):
        self.assertEqual(speakers.render([(9, "甲"), (4, "乙"), (4, "。"), (20, "丙"), (9, "丁")]),
                         "说话人A：甲\n\n说话人B：乙。\n\n说话人C：丙\n\n说话人A：丁")
        self.assertEqual(speakers.name(26), "说话人AA")

    def test_no_double_transcription_of_overlap(self):
        times = [(0, 5, 0), (2, 3, 1), (4.8, 6, 2), (6.2, 8, 2)]
        turns = list(speakers.ranges(times, speakers.RATE * 8))
        self.assertEqual([s for a, b, s in turns], [0, 1, 0, 2])
        self.assertEqual(sum(b-a for a, b, _ in turns), 8 * speakers.RATE)
        self.assertTrue(all(t[1] == u[0] for t, u in zip(turns, turns[1:])))

    def test_polish_keeps_labels(self):
        raw = "说话人A：第一段比较长的发言。\n\n说话人B：明白。\n\n说话人A：嗯。"
        result = speakers.polished(speakers.parse(raw), None, lambda s, _: [s],
                                   lambda s: "说话人C：错误归属", lambda _: None)
        self.assertEqual(result, raw)
        self.assertEqual(speakers.parse("我说，说话人A：好"), [])

    def test_repeated_quotes_are_ambiguous(self):
        source = "说话人A：明天交稿。\n\n说话人B：明天交稿。"
        self.assertFalse(speakers.attribution(source, "明天交稿"))
        self.assertEqual(speakers.attribution(source + "小王准备提纲。", "小王准备提纲"), "说话人B")

    def test_owner_is_not_speaker(self):
        raw = "说话人A：小林周五提交合同。"
        obj = '{"待办事项":[{"事项":"提交合同","证据":"小林周五提交合同","负责人":"小林","期限":"周五"}]}'
        self.assertIn("负责人：小林，期限：周五，发言：说话人A", worker.render_minutes([obj], [raw]))

    def test_long_turns_keep_their_label(self):
        class Tokenizer:
            encode = staticmethod(list)
        chunks = list(speakers.minutes_chunks([("说话人B", "你好。" * 60)], Tokenizer, worker.split_text, 50))
        self.assertGreater(len(chunks), 1)
        self.assertTrue(all(len(t) <= 50 and t.startswith("说话人B：") for t in chunks))
        self.assertEqual("".join(t.removeprefix("说话人B：") for t in chunks), "你好。" * 60)


if __name__ == "__main__":
    unittest.main()
