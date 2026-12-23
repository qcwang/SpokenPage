#!/bin/sh
# Run on an Apple Silicon Mac with native CPython 3.13.
set -eu
cd "$(dirname "$0")/.."
python="${PYTHON:-python3.13}"
if ! "$python" -c 'import platform, sys; sys.exit(0 if platform.system()=="Darwin" and platform.machine()=="arm64" and sys.version_info[:2]==(3,13) else 1)'; then
    echo "请安装 Apple Silicon 版 Python 3.13，或用 PYTHON 指定其路径。" >&2
    exit 1
fi
"$python" -m venv .venv
export PIP_DISABLE_PIP_VERSION_CHECK=1
export PIP_CACHE_DIR="$PWD/.venv/installer-cache"
.venv/bin/python3 -m pip install 'pip==26.3.1'
.venv/bin/python3 -m pip install --only-binary=:all: -r Engine/requirements.lock
.venv/bin/python3 -m pip check
echo "隔离环境已安装。可用 .venv/bin/python3 Engine/smoke.py 验证本地模型。"
