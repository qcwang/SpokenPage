#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="$PWD/声落纸.app"
if [[ "${1:-}" == "--standalone" ]]; then
  app="${2:?需要指定安装包暂存目录}/声落纸.app"
  [[ ! -e "$app" ]] || { echo "暂存目录中已存在应用" >&2; exit 1; }
fi
icons=.build/AppIcon.iconset
mkdir -p "$icons" "$app/Contents/MacOS" "$app/Contents/Resources"
if [[ ! -e .build/AppIcon.icns || Resources/AppIcon.png -nt .build/AppIcon.icns ]]; then
  for n in 16 32 128 256 512; do
    sips -z "$n" "$n" Resources/AppIcon.png --out "$icons/icon_${n}x${n}.png" >/dev/null
    sips -z "$((n*2))" "$((n*2))" Resources/AppIcon.png --out "$icons/icon_${n}x${n}@2x.png" >/dev/null
  done
  iconutil -c icns "$icons" -o .build/AppIcon.icns
fi
swiftc -O -whole-module-optimization -swift-version 5 -target arm64-apple-macos14.0 -module-cache-path .build/ModuleCache -parse-as-library Sources/*.swift -o .build/SpokenPage
cp Resources/Info.plist "$app/Contents/Info.plist"
if [[ "${1:-}" == "--standalone" ]]; then
  .venv/bin/python3 -I -B Scripts/bundle_runtime.py "$app/Contents/Resources/Runtime"
  # The bundled MLX library may require a newer OS than the native editor.
  mlx="$app/Contents/Resources/Runtime/lib/python3.13/site-packages/mlx/lib/libmlx.dylib"
  minimum=$(otool -arch arm64 -l "$mlx" | awk '/minos / {print $2}')
  if [[ -n "$minimum" && "${minimum%%.*}" -gt 14 ]]; then
    plutil -replace LSMinimumSystemVersion -string "$minimum" "$app/Contents/Info.plist"
  fi
else
  plutil -insert RuntimeBase -string "$PWD" "$app/Contents/Info.plist"
fi
# Retire the old generated resource directory, keeping the original local files intact.
if [[ -d "$app/Contents/Resources/Speakers" ]]; then
  mv "$app/Contents/Resources/Speakers" "$(mktemp -d .build/previous.XXXXXX)/Speakers"
fi
cp Resources/{Paper,AppIcon}.png .build/AppIcon.icns Engine/{worker,speakers,briefing,model_install}.py Engine/model_files.json "$app/Contents/Resources/"
mv .build/SpokenPage "$app/Contents/MacOS/SpokenPage"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
