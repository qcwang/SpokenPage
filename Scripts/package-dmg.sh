#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p releases .build/dmg
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
output="$PWD/releases/声落纸-${version}-arm64.dmg"
[[ ! -e "$output" ]] || { echo "已有同名安装包，未覆盖 $output" >&2; exit 1; }
work=$(mktemp -d "$PWD/.build/dmg/package.XXXXXX")
stage="$work/image"
mkdir "$stage"
echo "正在准备 $stage"
./build.sh --standalone "$stage"
app="$stage/声落纸.app"
codesign --verify --strict --deep "$app"
ln -s /Applications "$stage/Applications"
minimum=$(plutil -extract LSMinimumSystemVersion raw "$app/Contents/Info.plist")
cat > "$stage/安装说明.txt" <<EOF
声落纸 $version  ·  Apple 芯片 Mac  ·  macOS $minimum 或更高版本

请把「声落纸」拖到 Applications 文件夹，推出磁盘映像后从「应用程序」打开。
应用已包含运行环境。本地试用版采用临时签名，未经 Apple 公证。

首次使用时，请点录音库左下角的「设置」。
已有模型可直接选择本地目录。需要下载时，先选择下载位置，再按需下载。
语音转写使用 Qwen3-ASR-1.7B-8bit，精修、简报和问答使用 Qwen3-4B-MLX-4bit。
如需区分说话人，请另行配置该项模型。配置完成后可离线使用。
EOF
hdiutil create -fs HFS+ -format UDZO -volname "声落纸 $version" -srcfolder "$stage" "$work/release.dmg"
hdiutil verify -quiet "$work/release.dmg"
mv -n "$work/release.dmg" "$output"
echo "$output"
