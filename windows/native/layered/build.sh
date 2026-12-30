#!/usr/bin/env bash
# Run from the pinned BiliSail Windows SDK recipe checkout in its build image.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
test "$(git rev-parse HEAD)" = ff27455342b1908224fe10119dd880fa806bceb8
cp "$here"/processor.{h,patch} .
python3 - <<'PY'
from pathlib import Path

recipe = Path("scripts/bilisail-windows-sdk.sh")
source = recipe.read_text()
anchor = 'git -C mpv apply "$recipe"/packages/mpv-*.patch'
assert source.count(anchor) == 1
source = source.replace(anchor, anchor + """
git -C mpv apply "$recipe"/processor.patch
cp processor.h mpv/video/out/bilisail_processor.h
cp processor.h processor.patch sdk/provenance/
""")
recipe.write_text(source)
PY
bash scripts/bilisail-windows-sdk.sh
grep -aFq 'mpv_bilisail_set_processor_v1' sdk/libmpv-2.dll
sha256sum sdk/libmpv-2.dll mpv-dev-windows-*.zip
