#!/bin/bash
# 用隔離目錄測試實際 Codex CLI，所有外掛與設定均為現場建立的範例。
set -euo pipefail
cd "$(dirname "$0")/.."
CC_BIN="$PWD/.build/debug/cc2codex"
if [ "$#" -gt 0 ]; then CC_BIN="$1"; fi
test -x "$CC_BIN" || { echo "請先建置 cc2codex" >&2; exit 2; }
export REAL_CODEX
REAL_CODEX=$(command -v codex)
temp=$(mktemp -d)
trap 'rm -r "$temp"' EXIT
export HOME="$temp"
export CODEX_HOME="$temp/Codex Demo"
export CLAUDE_CONFIG_DIR="$temp/Claude Demo"
mkdir -p "$CODEX_HOME" "$CLAUDE_CONFIG_DIR/plugins"
cd "$temp"
cat > "$temp/input.py" <<'PY'
import json, pathlib, os, sys
base=pathlib.Path(os.environ["CLAUDE_CONFIG_DIR"])
mode=sys.argv[1]
sources={}
active={}
for name in ['example','notes','off','hook-only']:
    key=name+'@samples'
    root=base/'plugins/cache'/name/mode
    active[key]=name!='off'
    sources[key]=[{'scope':'user','installPath':str(root),'version':mode}]
    if name=='hook-only':
        (root/'hooks').mkdir(parents=True,exist_ok=True)
        (root/'hooks/hooks.json').write_text('{}')
        continue
    (root/'commands').mkdir(parents=True,exist_ok=True)
    (root/'commands/hello.md').write_text('---\ndescription: demo\n---\nDemo '+mode)
    if mode=='three':
        (root/'commands/world.md').write_text('---\ndescription: new entry\n---\nDemo')
    (root/'.mcp.json').write_text('{"mcpServers":{}}')
(base/'settings.json').write_text(json.dumps({'enabledPlugins':active}))
(base/'plugins/installed_plugins.json').write_text(json.dumps({'version':2,'plugins':sources}))
PY
/usr/bin/python3 -I input.py one
printf 'model_reasoning_effort = "medium"\n[plugins."unrelated@testing"]\nenabled = false\n' > "$CODEX_HOME/config.toml"
cp "$CODEX_HOME/config.toml" baseline
"$CC_BIN" sync --dry-run >/dev/null
cmp "$CODEX_HOME/config.toml" baseline
cat > "$temp/fixture-codex" <<'WRAP'
#!/bin/bash
set -eu
if [ "$1" = plugin ] && [ "$2" = add ] && [ "$3" = "notes@cc2codex-local" ] && [ ! -e "$HOME/already-failed" ]; then
    touch "$HOME/already-failed"
    exit 2
fi
exec "$REAL_CODEX" "$@"
WRAP
/usr/bin/install -m 755 "$temp/fixture-codex" "$temp/codex-failure"
if CC2CODEX_CLI="$temp/codex-failure" "$CC_BIN" sync > fault.log 2>&1; then
    echo "預期同步失敗，卻回報成功" >&2; exit 1
fi
tail -1 fault.log
test -e "$temp/already-failed"
if grep -q 'cc2codex-local' "$CODEX_HOME/config.toml"; then echo "回復不完整" >&2; exit 1; fi
grep -q 'unrelated@testing' "$CODEX_HOME/config.toml"
"$CC_BIN" sync --json > result.json
/usr/bin/python3 -I - <<'PY'
import json
d=json.load(open('result.json'))['dashboard']
assert d['managerEnabled']
assert {x['source']['name']:len(x['verified']) for x in d['items']}=={'example':1,'notes':1,'off':0,'hook-only':0}
PY
test ! -e "$CODEX_HOME/cc2codex/marketplace/plugins/example/.mcp.json"
test ! -e "$CODEX_HOME/cc2codex/marketplace/plugins/hook-only"
cp "$CODEX_HOME/config.toml" synced
/usr/bin/python3 -I input.py two
"$CC_BIN" render example@samples hello | grep -F 'Demo two'
"$CC_BIN" sync --json > same.json
cmp synced "$CODEX_HOME/config.toml"
/usr/bin/python3 -I -c 'import json; assert not json.load(open("same.json"))["changed"]'
/usr/bin/python3 -I input.py three
"$CC_BIN" sync --json > updated.json
/usr/bin/python3 -I -c 'import json; d=json.load(open("updated.json"));assert sum(len(x["verified"]) for x in d["dashboard"]["items"])==4'
"$CC_BIN" pause notes@samples --json > paused.json
if "$CC_BIN" render notes@samples hello > /dev/null 2>&1; then exit 1; fi
"$CC_BIN" resume notes@samples --json > resumed.json
"$CC_BIN" disconnect --yes --json > disconnected.json
if grep -q 'cc2codex-local' "$CODEX_HOME/config.toml"; then exit 1; fi
grep -q 'unrelated@testing' "$CODEX_HOME/config.toml"
test ! -e "$CODEX_HOME/cc2codex/marketplace"
echo "實際 Codex 的同步、即時讀取、更新、暫停、恢復、失敗回復與移除測試通過。"
