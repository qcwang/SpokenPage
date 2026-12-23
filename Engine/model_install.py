"""Explicit local model selection and verified, user-initiated downloads."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import signal
import sys
import tarfile
import tempfile
from urllib.error import URLError
from urllib.request import urlopen

CATALOG = json.loads(Path(__file__).with_name("model_files.json").read_text())
RELEASES = "https://github.com/k2-fsa/sherpa-onnx/releases/download/"
SEGMENT = "sherpa-onnx-pyannote-segmentation-3-0"
CATALOG["speakers"] = {
    "base": RELEASES,
    "files": {
        "speaker-segmentation-models/" + SEGMENT + ".tar.bz2":
            [6958444, "24615ee884c897d9d2ba09bb4d30da6bb1b15e685065962db5b02e76e4996488"],
        "speaker-recongition-models/3dspeaker_speech_eres2net_base_sv_zh-cn_3dspeaker_16k.onnx":
            [39593762, "f1ee61be04000b50392a63442e5dd9feaea7e81dddd494d3647cf1c3d88a1498"],
    }
}
ONNX = {"segmentation.onnx": [5992913, "220ad67ca923bef2fa91f2390c786097bf305bceb5e261d4af67b38e938e1079"],
        "embedding.onnx": list(CATALOG["speakers"]["files"].values())[1]}
FOLDERS = {"asr": "Qwen3-ASR-1.7B-8bit", "lm": "Qwen3-4B-MLX-4bit", "speakers": "Speakers"}


class ModelError(Exception):
    pass


def check(kind, folder, weights_checked=False):
    if folder.is_file():
        if folder.name not in (ONNX if kind == "speakers" else ["model.safetensors"]):
            raise ModelError("请选择对应的模型文件夹或其中的权重文件。")
        folder = folder.parent
    if (folder / FOLDERS[kind]).is_dir():
        folder = folder / FOLDERS[kind]
    if kind == "speakers":
        required = ONNX
    else:
        required = {key: value for key, value in CATALOG[kind]["files"].items()
                    if key not in ("LICENSE", "generation_config.json", "model.safetensors.index.json")}
    for name, (size, digest) in required.items():
        file = folder / name
        if not file.is_file():
            raise ModelError(f"缺少 {name}，请选择完整的 {FOLDERS[kind]} 目录。")
        if name.endswith(".json"):
            try:
                data = json.loads(file.read_text(encoding="utf-8"))
            except ValueError as exc:
                raise ModelError(f"{name} 无法读取。") from exc
            if not isinstance(data, dict) or not data or data.get("auto_map"):
                raise ModelError(f"{name} 配置不兼容。")
            if name == "config.json":
                expected = "qwen3_asr" if kind == "asr" else "qwen3"
                if data.get("model_type") != expected:
                    raise ModelError(f"模型类型不匹配，请选择 {FOLDERS[kind]}。")
        elif not file.stat().st_size:
            raise ModelError(f"{name} 文件为空。")
        if name.endswith((".onnx", ".safetensors")):
            if file.stat().st_size != size:
                raise ModelError(f"{name} 大小不符，请选择完整的 {FOLDERS[kind]}。")
            if not weights_checked:
                with file.open("rb") as stream:
                    if hashlib.file_digest(stream, "sha256").hexdigest() != digest:
                        raise ModelError(f"{name} 校验失败，请检查模型版本或重新下载。")
    return folder


def fetch(url):
    import certifi
    import ssl
    return urlopen(url, timeout=45, context=ssl.create_default_context(cafile=certifi.where()))


def download(kind, root, progress, opener=fetch):
    model = CATALOG[kind]
    dest = root / FOLDERS[kind]
    if os.path.lexists(dest):
        raise ModelError("同名目录已存在。请选择本地模型，或更换下载位置。")
    total = sum(size for size, _ in model["files"].values())
    if shutil.disk_usage(root).free < total + 20_000_000:
        raise ModelError("可用空间不足，请更换下载位置。")
    done, last = 0, -1
    with tempfile.TemporaryDirectory(dir=root, prefix=".SpokenPage-") as tmp:
        stage = Path(tmp) / "model"
        stage.mkdir()
        # Fail on small file errors before transferring large weights.
        for name, (size, digest) in sorted(model["files"].items(), key=lambda pair: pair[1][0]):
            path = stage / name
            if kind == "speakers":
                path = Path(tmp) / "segment.tar.bz2" if name.endswith(".bz2") else stage / "embedding.onnx"
            sha = hashlib.sha256()
            count = 0
            with opener(model["base"] + name) as stream, path.open("xb") as out:
                while block := stream.read(1024 * 1024):
                    count += len(block)
                    if count > size:
                        raise ModelError("下载大小异常，请稍后重试。")
                    out.write(block)
                    sha.update(block)
                    pct = (done + count) * 100 // total
                    if pct != last:
                        progress(pct)
                        last = pct
            if count != size or sha.hexdigest() != digest:
                raise ModelError("下载文件校验失败，请检查网络后重试。")
            done += size
            if path.name == "segment.tar.bz2":
                with tarfile.open(path, "r:bz2") as archive:
                    for src, dst in [("model.onnx", "segmentation.onnx"), ("LICENSE", "segmentation-LICENSE")]:
                        with archive.extractfile(SEGMENT + "/" + src) as f, (stage / dst).open("xb") as out:
                            shutil.copyfileobj(f, out)
        check(kind, stage, weights_checked=kind != "speakers")
        if os.path.lexists(dest):
            raise ModelError("目录已被占用，请更换下载位置。")
        stage.rename(dest)
    return dest


def stop(*_):
    raise SystemExit(130)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, stop)
    try:
        req = json.loads(sys.stdin.readline())
        path = Path(req["path"])
        if not path.is_absolute() or not path.exists():
            raise ModelError("找不到所选路径，请重新选择。")
        if req["action"] == "download":
            result = download(req["kind"], path, lambda p: print(json.dumps({"status": str(p)}), flush=True))
        elif req["action"] == "link":
            result = check(req["kind"], path)
        else:
            raise ModelError("无效的设置请求。")
        print(json.dumps({"text": str(result)}))
    except ModelError as exc:
        print(json.dumps({"error": str(exc)}))
        sys.exit(1)
    except (URLError, TimeoutError, ConnectionError):
        print(json.dumps({"error": "无法完成下载，请检查网络连接或选择本地模型。"}))
        sys.exit(1)
    except Exception:
        print(json.dumps({"error": "模型文件处理失败，请检查文件、目录权限和磁盘空间。"}))
        sys.exit(1)
