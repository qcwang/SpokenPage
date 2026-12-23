"""Local Mac smoke test with synthetic Mandarin only. Run from the project venv."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import wave

SCRIPT = Path(__file__).resolve().with_name("worker.py")
SAMPLE = ("今天我们讨论播客改版。第一期先做十分钟，不对，改为十五分钟。"
          "小陈负责在周五之前交提纲。要不要加一段音乐，还没有决定。后面还要整理听众反馈。")


def job(action, **args):
    name = "Qwen3-ASR-1.7B-8bit" if action == "transcribe" else "Qwen3-4B-MLX-4bit"
    args.update(action=action, modelPath=str(Path.home() / "Models" / name),
                speakerPath=str(SCRIPT.parent / "Speakers"))
    start = time.monotonic()
    proc = subprocess.run(
        ["/usr/bin/time", "-l", sys.executable, "-I", "-u", str(SCRIPT)],
        input=json.dumps(args) + "\n", capture_output=True, text=True, timeout=240,
    )
    results = [json.loads(line) for line in proc.stdout.splitlines()]
    print(action, f"{time.monotonic() - start:.2f}s", flush=True)
    for line in proc.stderr.splitlines():
        if proc.returncode or "peak memory footprint" in line:
            print(line)
    if proc.returncode or not results or not results[-1].get("text", "").strip():
        raise RuntimeError(results)
    assert all(set(event) == {"status"} for event in results[:-1])
    output = results[-1]["text"]
    assert "<think>" not in output
    print(output, flush=True)
    return output


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as directory:
        aiff = Path(directory) / "source.aiff"
        wav = Path(directory) / "speech.wav"
        subprocess.run(["say", "-v", "Tingting", "-o", aiff, SAMPLE], check=True)
        subprocess.run(["afconvert", aiff, wav, "-f", "WAVE", "-d", "LEI16@16000", "-c", "1"], check=True)
        with wave.open(str(wav)) as source:
            duration = source.getnframes() / source.getframerate()
            if not duration:
                raise RuntimeError("系统语音不可用，请在能使用语音合成和 Metal 的 Mac 终端执行。")
            print(f"测试语音 {duration:.3f}s", SAMPLE, flush=True)
        transcript = job("transcribe", audio=str(wav))
        job("polish", text=transcript)
        minutes = job("minutes", text=transcript)
        edited = job("minutes", text="今天我们讨论播客改版。第一期先做十分钟，不对，改为十五分钟。小陈负责在周五之前交提纲。要不要加一段音乐还没有决定。")
        for body in (minutes, edited):
            tasks, sep, pending = body.partition("待确认问题")
            assert sep and "音乐" in pending and "音乐" not in tasks
            assert "十五分钟" in tasks and "小陈" in tasks and "周五" in tasks
        assert "整理听众反馈（负责人：未提及，期限：未提及）" in minutes
