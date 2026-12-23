"""Build a relocatable Python runtime for the Apple Silicon DMG from the locked environment."""
from importlib.metadata import distribution
from pathlib import Path
import os
import shutil
import subprocess
import sys
import sysconfig


def copy(src, dst):
    dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy(src, dst)


def build(dest):
    if sys.version_info[:2] != (3, 13) or os.uname().machine != 'arm64':
        raise SystemExit('请使用 arm64 Python 3.13 构建')
    dest.mkdir()
    lib = dest / 'lib'
    std = lib / 'python3.13'
    packages = std / 'site-packages'
    executable = dest / 'bin/python3'
    framework = Path(sys.base_prefix).resolve()
    # Homebrew's bin/python3 is a launcher tied to the framework directory layout.
    copy(framework / 'Resources/Python.app/Contents/MacOS/Python', executable)
    copy(framework / 'Python', lib / 'libpython3.13.dylib')
    copy(framework.parents[3] / 'LICENSE', dest / 'Licenses/Python.txt')
    shutil.copytree(Path(sysconfig.get_path('stdlib')).resolve(), std,
                    ignore=shutil.ignore_patterns('__pycache__', '*.pyc', 'site-packages', 'test',
                                                  'config-3.13-darwin', 'ensurepip', 'idlelib', 'tkinter'))
    # Only ship files recorded by the locked wheels. No virtualenv scripts, caches or user data.
    for row in Path('Engine/requirements.lock').read_text().splitlines():
        name, version = row.split('==')
        dist = distribution(name)
        if dist.version != version or not dist.files:
            raise SystemExit(f'需要安装 {row}')
        for member in dist.files:
            if (member.is_absolute() or {'..', '__pycache__', 'tests'} & set(member.parts) or
                    member.suffix in {'.pyc', '.pyo'} or member.name == 'direct_url.json'):
                continue
            copy(member.locate(), packages / member)
    # Rewrite only the staged copies. The Homebrew installation is never modified.
    queue = [executable, lib / 'libpython3.13.dylib', *std.rglob('*.so'), *std.rglob('*.dylib')]
    for obj in queue:
        lines = subprocess.check_output(['otool', '-arch', 'arm64', '-L', obj], text=True)
        edits = []
        for line in lines.splitlines():
            dep = line.strip().split(' (compatibility version')[0]
            if not dep.startswith('/opt/homebrew/') or ' (compatibility version' not in line:
                continue
            src = Path(dep)
            target = lib / ('libpython3.13.dylib' if src.name == 'Python' else src.name)
            if target == obj:
                edits.extend(['-id', '@rpath/' + target.name])
                continue
            if not target.exists():
                copy(src, target)
                queue.append(target)
                prefix = src.parent.parent
                for pattern in ('LICENSE*', 'COPYING*', 'COPYRIGHT*'):
                    for license_file in prefix.glob(pattern):
                        copy(license_file, dest / 'Licenses' / prefix.name / license_file.name)
            edits.extend(['-change', dep, '@loader_path/' + os.path.relpath(target, obj.parent)])
        if edits:
            obj.chmod(obj.stat().st_mode | 0o200)
            subprocess.run(['install_name_tool', *edits, obj], check=True)
            subprocess.run(['codesign', '--force', '--sign', '-', obj], check=True)
    if any(p.is_symlink() or p.suffix in {'.onnx', '.safetensors', '.gguf'} for p in dest.rglob('*')):
        raise SystemExit('运行环境包含意外的符号链接或模型文件')
    subprocess.run([executable, '-I', '-B', '-c', """
import sys, pathlib, ssl, sqlite3, lzma, decimal, certifi, numpy, scipy
root = pathlib.Path(sys.executable).resolve().parents[1]
assert all(pathlib.Path(p).resolve().is_relative_to(root) for p in sys.path), sys.path
print('运行环境检查通过', sys.version)
"""], check=True, cwd='/')


if __name__ == '__main__':
    build(Path(sys.argv[1]).resolve())
