#!/bin/zsh
# Builds Shion, installs it to ~/Applications, installs the Claude Code hook and launches it.
#   ./install.sh                 install / update
#   ./install.sh --remove-hooks  remove only Shion's hooks from ~/.claude/settings.json
#   ./install.sh --uninstall     remove the app, its hooks and ~/.shion
set -euo pipefail
cd "${0:A:h}"

HOOK="$HOME/.shion/shion-hook.sh"
SETTINGS="$HOME/.claude/settings.json"

patch_hooks() {  # $1 = add | remove
  [[ -f "$SETTINGS" ]] && cp "$SETTINGS" "$SETTINGS.shion-backup-$(date +%Y%m%d-%H%M%S)"
  /usr/bin/python3 - "$SETTINGS" "$1" <<'PY'
import json, os, sys
path, mode = sys.argv[1], sys.argv[2]
cmd = "~/.shion/shion-hook.sh"
events = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure",
          "PermissionRequest", "Notification", "PreCompact", "Stop", "StopFailure", "SessionEnd"]
data = json.load(open(path)) if os.path.exists(path) else {}
hooks = data.setdefault("hooks", {})
for ev in list(hooks):  # drop any previous Shion entries
    groups = []
    for g in hooks[ev]:
        g["hooks"] = [h for h in g.get("hooks", []) if h.get("command") != cmd]
        if g["hooks"]:
            groups.append(g)
    if groups:
        hooks[ev] = groups
    else:
        del hooks[ev]
if mode == "add":
    for ev in events:
        hooks.setdefault(ev, []).append({"matcher": "", "hooks": [{"type": "command", "command": cmd, "timeout": 5}]})
if not hooks:
    del data["hooks"]
os.makedirs(os.path.dirname(path), exist_ok=True)
with open(path, "w") as f:
    json.dump(data, f, indent=2, ensure_ascii=False)
    f.write("\n")
print(("added" if mode == "add" else "removed"), "Shion hooks in", path)
PY
}

case "${1:-}" in
  --remove-hooks)
    patch_hooks remove
    exit 0 ;;
  --uninstall)
    pkill -x Shion 2>/dev/null || true
    patch_hooks remove
    rm -rf "$HOME/Applications/Shion.app" "$HOME/.shion"
    defaults delete com.shion.mascot 2>/dev/null || true
    echo "Shion removed. You can also remove it from System Settings > Privacy & Security > Accessibility."
    exit 0 ;;
esac

./build.sh
mkdir -p "$HOME/Applications" "$HOME/.shion"
pkill -x Shion 2>/dev/null || true
rm -rf "$HOME/Applications/Shion.app"
cp -R build/Shion.app "$HOME/Applications/"
install -m 755 Resources/shion-hook.sh "$HOOK"
patch_hooks add
open "$HOME/Applications/Shion.app"
cat <<MSG

Shion is installed and running (~/Applications/Shion.app).

To track the Claude desktop app as well, allow Accessibility:
  System Settings > Privacy & Security > Accessibility > turn on Shion
Claude Code sessions in the terminal work without it.
MSG
