#!/bin/bash
# 比對公開版管理外掛與程式產生的同版本入口，不使用本機 Claude Code 資料。
set -euo pipefail
cd "$(dirname "$0")/.."
test "$#" -eq 1
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
"$1" export-plugin "$work/manager"
python3 -I - "$work/manager" <<'PYTHON'
from pathlib import Path
import json, sys
root=Path(sys.argv[1])
expected={f.relative_to(root) for f in root.rglob('*') if f.is_file()}
actual={f for d in (Path('plugins/cc2codex'),Path('.agents/plugins')) for f in d.rglob('*') if f.is_file()}
assert expected==actual
for f in expected:
    if f.suffix=='.json':
        assert json.loads(f.read_bytes())==json.loads((root/f).read_bytes()), f
    else:
        assert f.read_bytes()==(root/f).read_bytes(), f
    assert b'/Users/' not in f.read_bytes()
print('已核對獨立 Codex 外掛及三個管理入口。')
PYTHON
