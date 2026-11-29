#!/bin/zsh
# Re-renders the README images in docs/images from docs/showcase.html (needs Google Chrome).
set -euo pipefail
cd "${0:A:h}/.."
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
[[ -x "$CHROME" ]] || { echo "Google Chrome not found"; exit 1; }

render() {  # name width height
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=2 \
    --allow-file-access-from-files --virtual-time-budget=1500 --window-size="$2,$3" \
    --screenshot="$PWD/docs/images/$1.png" "file://$PWD/docs/showcase.html#$1" >/dev/null 2>&1
  echo "docs/images/$1.png"
}
render hero 1280 520
render done 640 300
render input 640 360
render thought 640 300
render list 640 440
