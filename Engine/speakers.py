"""File-local speaker clusters and non-overlapping ranges for mono ASR."""
import re

RATE = 16000
LABEL = re.compile(r"(?m)^[ \t]*(说话人[A-Z]+)[ \t]*[：:][ \t]*")


class SpeakerError(Exception):
    pass


def name(index):
    value = ""
    while index >= 0:
        index, remainder = divmod(index, 26)
        value = chr(65 + remainder) + value
        index -= 1
    return "说话人" + value


def parse(text):
    """Parse only our paragraph prefixes. Preserve any freeform introduction."""
    labels = list(LABEL.finditer(text))
    if not labels:
        return []
    parts = []
    if before := text[:labels[0].start()].strip():
        parts.append(("", before))
    for i, label in enumerate(labels):
        end = labels[i + 1].start() if i + 1 < len(labels) else len(text)
        parts.append((label[1], text[label.end():end].strip()))
    return parts


def render(turns):
    """Name speakers in first audible order, never by raw cluster id."""
    names, lines = {}, []
    last = None
    for identity, text in turns:
        if not text.strip():
            continue
        if lines and last == identity:
            lines[-1] += text.strip()
        else:
            if identity not in names:
                names[identity] = name(len(names))
            lines.append(names[identity] + "：" + text.strip())
        last = identity
    return "\n\n".join(lines)


def ranges(segments, total):
    # Output one attribution per sample. Split brief cross-talk at its midpoint.
    # A fully nested interjection temporarily takes the floor, then returns it.
    events = {}
    for start, end, speaker in segments:
        start, end = max(0, round(start * RATE)), min(total, round(end * RATE))
        if end <= start:
            continue
        key = (start, end, speaker)
        events.setdefault(start, []).append((True, key))
        events.setdefault(end, []).append((False, key))
    active, runs = set(), []

    def add(a, b, identity):
        if b <= a:
            return
        if runs and runs[-1][2] == identity:
            runs[-1][1] = b
        else:
            runs.append([a, b, identity])

    previous = 0
    for pos, changes in sorted(events.items()):
        if active:
            first, latest = min(active), max(active)
            if first[1] < latest[1]:
                middle = (previous + pos) // 2
                add(previous, middle, first[2])
                add(middle, pos, latest[2])
            else:
                add(previous, pos, latest[2])
        for opening, item in changes:
            if opening:
                active.add(item)
            else:
                active.discard(item)
        previous = pos

    # Keep short pauses and consonants at boundaries. Limit silence at the edges.
    padding = int(RATE * 0.24)
    for i, (a, b, identity) in enumerate(runs):
        left = (runs[i-1][1] + a) // 2 if i else 0
        right = (b + runs[i+1][0]) // 2 if i+1 < len(runs) else total
        yield max(left, a-padding), min(right, b+padding), identity


def voice_windows(samples, spans, extractor, report):
    """Take multiple measurements inside long stretches of uninterrupted speech."""
    import numpy as np

    windows, indices, vectors = [], [], []
    for i, (start, end, _) in enumerate(spans):
        if i % 25 == 0:
            report(f"正在核对说话人 · {i + 1} / {len(spans)}")
        start, end = max(0, round(start * RATE)), min(len(samples), round(end * RATE))
        n = max(1, round((end - start) / (3.7 * RATE)))
        for j in range(n):
            left = start + (end - start) * j // n
            right = start + (end - start) * (j + 1) // n
            windows.append((left, right, i))
            if right - left < .45 * RATE:
                continue
            stream = extractor.create_stream()
            stream.accept_waveform(RATE, samples[left:right])
            stream.input_finished()
            if not extractor.is_ready(stream):
                continue
            vector = np.asarray(extractor.compute(stream), dtype=np.float32)
            length = np.linalg.norm(vector)
            if np.isfinite(length) and length > 1e-6:
                indices.append(len(windows) - 1)
                vectors.append(vector / length)
    return windows, indices, np.asarray(vectors)


def voice_centers(vectors, durations, count):
    """Learn recurring voices from longer speech, excluding isolated noisy clips."""
    import numpy as np
    from scipy.cluster.hierarchy import fcluster, linkage

    anchors = np.flatnonzero(durations >= 1.5)
    # A rapid exchange may consist mostly of short replies.
    if len(anchors) < max(2, count, len(durations) / 2):
        anchors = np.flatnonzero(durations >= .8)
    if len(anchors) < max(2, count):
        return None
    # Bound the quadratic linkage matrix even for multi-hour recordings.
    if len(anchors) > 1500:
        anchors = anchors[np.linspace(0, len(anchors) - 1, 1500, dtype=int)]
    voices = vectors[anchors]
    tree = linkage(voices, method="average", metric="cosine")
    groups = fcluster(tree, .70, criterion="distance")
    if count and groups.max() < count:
        groups = fcluster(tree, count, criterion="maxclust")
    # Count independent samples, so a few long noisy windows don't outweigh
    # a less frequent speaker. Cap the required evidence for long meetings.
    support = np.bincount(groups)
    minimum = 1 if count else min(5, len(anchors) * .01)
    ids = [i for i in np.argsort(-support) if support[i] >= minimum]
    if not ids:
        return None
    if count:
        ids = ids[:count]
    centers = np.array([voices[groups == i].mean(0) for i in ids])
    return centers / np.maximum(1e-6, np.linalg.norm(centers, axis=1, keepdims=True))


def relink(samples, spans, windows, indices, vectors, count):
    """Match each window to the same file-wide set, irrespective of initial ids."""
    import numpy as np

    durations = np.array([(windows[j][1] - windows[j][0]) / RATE for j in indices])
    centers = voice_centers(vectors, durations, count)
    if centers is None:
        return spans
    scores = vectors @ centers.T
    labels = np.full(len(windows), -1, dtype=int)
    for j, score in zip(indices, scores):
        best = score.argmax()
        if score[best] >= .25:
            labels[j] = best

    # Resolve unmeasurable fragments against the closest audible boundary.
    # Never issue a new identity for a breath or a fraction of a word.
    known = np.flatnonzero(labels >= 0)
    if not len(known):
        return spans
    for j in np.flatnonzero(labels < 0):
        a, b, _ = windows[j]
        pos = known.searchsorted(j)
        neighbors = known[max(0, pos-1):pos+1]
        closest = min(neighbors, key=lambda k: max(a-windows[k][1], windows[k][0]-b, 0))
        labels[j] = labels[closest]

    # A change inside a long span should break at a quiet point, not mid-word.
    result = []
    for j, (a, b, origin) in enumerate(windows):
        if j and origin == windows[j-1][2]:
            if labels[j] == labels[j-1]:
                result[-1][1] = b / RATE
                continue
            block = RATE // 20
            start = a - 12 * block
            frames = samples[start:a + 12 * block].reshape(-1, block)
            a = start + int(np.argmin((frames ** 2).mean(axis=1))) * block + block // 2
            result[-1][1] = a / RATE
        result.append([a / RATE, b / RATE, int(labels[j])])
    return result


def detect(source, count, report, directory):
    """Keep first-pass boundaries until voices have been compared across the file."""
    import numpy as np
    try:
        import sherpa_onnx as s
    except ImportError as exc:
        raise SpeakerError("说话人组件未安装，请运行 Engine/bootstrap.sh 或选择普通转写。") from exc
    segmentation = directory / "segmentation.onnx"
    embedding = directory / "embedding.onnx"
    if not segmentation.is_file() or not embedding.is_file():
        raise SpeakerError("缺少说话人模型，请在设置中选择模型或使用普通转写。")
    total = source.getnframes()
    if total < RATE and count == 0:
        return []
    report("正在区分说话人")
    config = s.OfflineSpeakerDiarizationConfig(
        segmentation=s.OfflineSpeakerSegmentationModelConfig(
            pyannote=s.OfflineSpeakerSegmentationPyannoteModelConfig(model=str(segmentation)),
            num_threads=3),
        embedding=s.SpeakerEmbeddingExtractorConfig(model=str(embedding), num_threads=3),
        clustering=s.FastClusteringConfig(num_clusters=-1, threshold=0.55),
        min_duration_on=0.25, min_duration_off=0.35)
    if not config.validate():
        raise SpeakerError("说话人模型不可用，请选择普通转写。")
    diarizer = s.OfflineSpeakerDiarization(config)
    samples = np.frombuffer(source.readframes(total), dtype="<i2").astype(np.float32)
    source.rewind()
    if len(samples) != total:
        raise SpeakerError("音频不完整，请检查原音。")
    samples /= 32768
    if not samples.size or (samples.max() < 0.0001 and samples.min() > -0.0001):
        return []
    progress = -1

    def update(done, n):
        nonlocal progress
        percent = int(100 * done / max(1, n))
        if progress != percent:
            progress = percent
            report(f"正在区分说话人 · {percent}%")
        return 0

    result = diarizer.process(samples, callback=update)
    spans = [(r.start, r.end, r.speaker) for r in result.sort_by_start_time()]
    del diarizer, result
    if len(spans) > 1 and (count or len({s for _, _, s in spans}) > 1):
        extractor = s.SpeakerEmbeddingExtractor(config.embedding)
        windows, indices, vectors = voice_windows(samples, spans, extractor, report)
        spans = relink(samples, spans, windows, indices, vectors, count)
    turns = list(ranges(spans, total))
    found = len({speaker for _, _, speaker in turns})
    if count and found != count:
        raise SpeakerError(f"无法可靠分成 {count} 位说话人，请改用自动识别或检查原音。")
    return turns if found > 1 else []


def attribution(source, quote):
    # Ambiguous/repeated quotes are not a basis for attributing a statement.
    matches = {label for label, text in parse(source) if quote and quote in text}
    return matches.pop() if len(matches) == 1 else ""


def polished(turns, tokenizer, split_text, generate, report):
    # Never ask the LM to infer, copy, or reorder speaker identifiers.
    lines = []
    for index, (label, text) in enumerate(turns, 1):
        report(f"正在精修对话 · 第 {index} / {len(turns)} 段")
        parts = []
        for chunk in split_text(text, tokenizer):
            edited = generate(chunk) if len(chunk) >= 8 else chunk
            parts.append(chunk if LABEL.search(edited) else edited)
        lines.append((label + "：" if label else "") + "\n".join(parts))
    return "\n\n".join(lines)


def minutes_chunks(turns, tokenizer, split_text, budget=2400):
    # Repeat the prefix if an unusually long turn itself spans multiple chunks.
    group = ""
    for label, text in turns:
        prefix = label + "：" if label else ""
        for part in split_text(text, tokenizer, budget=budget - len(tokenizer.encode(prefix)) - 4):
            line = prefix + part
            combined = group + "\n" + line if group else line
            if group and len(tokenizer.encode(combined)) > budget:
                yield group
                group = line
            else:
                group = combined
    if group:
        yield group
