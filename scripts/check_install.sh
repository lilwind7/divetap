#!/bin/bash
# Exercise install, upgrade, removal, conflicts and rollback without user settings.
set -euo pipefail
cd "$(dirname "$0")/.."
sandbox=$(mktemp -d)
trap 'rm -rf "$sandbox"' EXIT
export HOME="$sandbox/home with spaces" CODEX_HOME="$sandbox/isolated codex"
mkdir -p "$HOME" "$CODEX_HOME"
cli="$HOME/.local/bin/divetap"
skill="$CODEX_HOME/skills/divetap"
setup() { bash scripts/setup.sh "$@"; }
refuse() {
    if "$@" >/dev/null 2>&1; then printf 'Expected a safe refusal\n' >&2; exit 1; fi
}

codex mcp add keep-me -- /usr/bin/true >/dev/null
before=$(codex mcp get keep-me --json)
setup install
registered=$(codex mcp get divetap --json)
[[ -x "$cli" && -f "$skill/SKILL.md" ]]
"$cli" demo | grep -q '"desktop_used":false'
[[ -f "$skill/.divetap-stdio-v1" ]]
DIVETAP_SKIP_REFRESH=1 setup install
[[ ! -e "$skill/.divetap-stdio-v1" ]]
setup install
[[ -f "$skill/.divetap-stdio-v1" ]]
[[ "$(codex mcp get divetap --json)" == "$registered" ]]
printf 'local edit\n' >> "$skill/SKILL.md"
refuse setup install
refuse setup uninstall
grep -q "local edit" "$skill/SKILL.md"
cp skills/divetap/SKILL.md "$skill/SKILL.md"
setup uninstall
setup uninstall
[[ ! -e "$cli" && ! -L "$cli" && ! -e "$skill" ]]
refuse codex mcp get divetap --json
[[ "$(codex mcp get keep-me --json)" == "$before" ]]

echo user-owned > "$cli"
refuse setup install
[[ "$(cat "$cli")" == user-owned ]]
unlink "$cli"
codex mcp add divetap -- /usr/bin/false >/dev/null
refuse setup install
refuse setup uninstall
codex mcp get divetap --json | grep -q '/usr/bin/false'
codex mcp remove divetap >/dev/null

# Simulate an unavailable Codex writer after staging. The old system must remain intact.
mkdir -p "$sandbox/blocked"
cat > "$sandbox/blocked/codex" <<'SH'
#!/bin/bash
if [[ "$2" == get ]]; then echo "No MCP server named 'divetap' found" >&2; fi
exit 1
SH
chmod 700 "$sandbox/blocked/codex"
PATH="$sandbox/blocked:$PATH" refuse setup install
[[ ! -L "$cli" && ! -e "$skill" ]]
echo "Install, update, collision, rollback and uninstall checks passed."
