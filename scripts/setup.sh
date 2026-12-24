#!/bin/bash
# macOS ships Bash 3.2. Keep installation local, auditable and reversible.
set -euo pipefail
umask 077
cd "$(dirname "$0")/.."
action=${1:-install}
skills="${CODEX_HOME:-$HOME/.codex}/skills"
skill="$skills/divetap"
exe="$skill/scripts/divetap"
link="$HOME/.local/bin/divetap"
binary=".build/release/divetap"
fail() { printf '%s\n' "$1" >&2; exit 1; }
occupied() { [[ -e "$1" || -L "$1" ]]; }
command -v codex >/dev/null || fail "Install the Codex CLI first."
[[ "$action" == install || "$action" == uninstall ]] || fail "Use install or uninstall."
[[ "$skills" == /* && "$HOME" == /* ]] || fail "HOME and CODEX_HOME must use absolute paths."

# An exact path, argument list and file checksums identify an installation.
# Never let 'codex mcp add' silently overwrite a different server with this name.
registered=0
error_file=$(mktemp)
trap 'unlink "$error_file"' EXIT
if entry=$(codex mcp get divetap --json 2>"$error_file"); then
    command_path=$(printf '%s' "$entry" | /usr/bin/plutil -extract transport.command raw -o - - 2>/dev/null || true)
    arg=$(printf '%s' "$entry" | /usr/bin/plutil -extract transport.args.0 raw -o - - 2>/dev/null || true)
    if [[ "$command_path" != "$exe" || "$arg" != mcp ]] ||
        printf '%s' "$entry" | /usr/bin/plutil -extract transport.args.1 raw -o - - >/dev/null 2>&1; then
        fail "A different Codex MCP server already uses the name divetap. No changes made."
    fi
    registered=1
elif ! grep -Fq "No MCP server named 'divetap' found" "$error_file"; then
    fail "Could not inspect the Codex registration. No changes made."
fi
unlink "$error_file"
trap - EXIT

checksums() {
    ( cd "$1" && /usr/bin/shasum -a 256 SKILL.md agents/openai.yaml scripts/divetap )
}
if occupied "$link"; then
    [[ -L "$link" && "$(readlink "$link")" == "$exe" ]] ||
        fail "An unrelated command exists at $link. No changes made."
fi
if occupied "$skill"; then
    [[ -d "$skill" && ! -L "$skill" && -f "$skill/.divetap-sha256" ]] ||
        fail "An unrelated skill exists at $skill. No changes made."
    count=6
    if occupied "$skill/.divetap-stdio-v1"; then
        [[ -f "$skill/.divetap-stdio-v1" && ! -L "$skill/.divetap-stdio-v1" &&
            "$(cat "$skill/.divetap-stdio-v1")" == "$(awk '$2=="scripts/divetap"{print $1}' "$skill/.divetap-sha256")" ]] ||
            fail "The local update marker was modified. No changes made."
        count=7
    fi
    [[ -z "$(find "$skill" -type l -print -quit)" &&
       "$(find "$skill" -mindepth 1 | wc -l | tr -d ' ')" == "$count" &&
       "$(checksums "$skill")" == "$(cat "$skill/.divetap-sha256")" ]] ||
        fail "The installed skill has been modified. Preserve your edits before updating it."
fi

remove_owned() {
    # Only call on a validated installation or this invocation's staging directory.
    rm -f "$1/SKILL.md" "$1/scripts/divetap" "$1/agents/openai.yaml" "$1/.divetap-sha256" "$1/.divetap-stdio-v1"
    rmdir "$1/scripts" "$1/agents" "$1"
}

if [[ "$action" == uninstall ]]; then
    if [[ "$registered" == 1 ]]; then codex mcp remove divetap; fi
    if [[ -L "$link" ]]; then unlink "$link"; fi
    if [[ -d "$skill" ]]; then remove_owned "$skill"; fi
    echo "DiveTap removed. Existing receipt metadata and Skydive data were left alone."
    exit 0
fi

[[ -x "$binary" ]] || fail "Run make install to build the release binary first."
mkdir -p "$skills" "$HOME/.local/bin"
stage=$(mktemp -d "$skills/.divetap.XXXXXXXX")
backup="$stage/previous"
mkdir -p "$stage/new/agents" "$stage/new/scripts"
new_link=0
swapped=0
rollback() {
    if [[ "$new_link" == 1 ]]; then unlink "$link"; fi
    if [[ "$swapped" == 1 ]]; then mv "$skill" "$stage/new"; fi
    if [[ -d "$backup" ]]; then mv "$backup" "$skill"; fi
    if [[ -d "$stage/new" ]]; then remove_owned "$stage/new"; fi
    rmdir "$stage"
}
trap rollback EXIT
install -m 600 skills/divetap/SKILL.md "$stage/new/SKILL.md"
install -m 600 skills/divetap/agents/openai.yaml "$stage/new/agents/openai.yaml"
install -m 700 "$binary" "$stage/new/scripts/divetap"
checksums "$stage/new" > "$stage/new/.divetap-sha256"
"$stage/new/scripts/divetap" demo >/dev/null
if [[ "${DIVETAP_SKIP_REFRESH:-0}" != 1 ]]; then
    awk '$2=="scripts/divetap"{print $1}' "$stage/new/.divetap-sha256" > "$stage/new/.divetap-stdio-v1"
fi
if [[ -d "$skill" ]]; then mv "$skill" "$backup"; fi
mv "$stage/new" "$skill"
swapped=1
if ! occupied "$link"; then ln -s "$exe" "$link"; new_link=1; fi
if [[ "$registered" == 0 ]]; then codex mcp add divetap -- "$exe" mcp; fi
trap - EXIT
if [[ -d "$backup" ]]; then remove_owned "$backup"; fi
rmdir "$stage"
printf 'Installed DiveTap %s.\n' "$("$exe" --version)"
if [[ "${DIVETAP_SKIP_REFRESH:-0}" != 1 && -S "${CODEX_HOME:-$HOME/.codex}/app-server-control/app-server-control.sock" ]]; then
    # The installation has committed. A disconnected client must not undo it.
    if ! /usr/bin/python3 -I -B scripts/refresh_mcp.py --auto; then
        echo "DiveTap is installed. Existing clients may still use the previous version." >&2
    fi
else
    echo "New connections use this build. Independent connections older than 0.11.1 need a one-time reconnect."
fi
