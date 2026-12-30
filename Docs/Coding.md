# Coding activity on your phone

Drift Host can show the last reported state of local Codex and Claude Code sessions. A waiting session puts an amber terminal button in the viewer. Tap it, or open **Session options → Coding activity**, to see recent sessions. This feature reports status only. Make decisions in the coding tool itself.

## Build the hook

Run these commands from the repository root on the Mac. Use a destination you own, and check for an existing executable before installing.

```sh
swift build --package-path Engine -c release --product drift-status
bin_dir="$(swift build --package-path Engine -c release --show-bin-path)"
mkdir -p "$HOME/.local/bin"
install -m 700 "$bin_dir/drift-status" "$HOME/.local/bin/drift-status"
```

## Choose where to report

Use [Codex hooks](https://developers.openai.com/codex/hooks/) or [Claude Code hooks](https://code.claude.com/docs/en/hooks) on the same Mac and user account as Drift Host. For a single project, the usual files are `.codex/hooks.json` and `.claude/settings.local.json`. For all projects, use `$CODEX_HOME/hooks.json` (normally `~/.codex/hooks.json`) or `~/.claude/settings.json`.

Merge the events you want with any existing `hooks` entries. Preserve existing handlers. This example is for Codex. For Claude Code, replace the argument `Codex` with `'Claude Code'`, including the single quotes. Review and trust the commands in your tool if prompted.

```json
{
  "hooks": {
    "SessionStart": [
      { "hooks": [{ "type": "command", "command": "\"$HOME/.local/bin/drift-status\" Codex" }] }
    ],
    "UserPromptSubmit": [
      { "hooks": [{ "type": "command", "command": "\"$HOME/.local/bin/drift-status\" Codex" }] }
    ],
    "PermissionRequest": [
      { "hooks": [{ "type": "command", "command": "\"$HOME/.local/bin/drift-status\" Codex" }] }
    ],
    "PostToolUse": [
      { "hooks": [{ "type": "command", "command": "\"$HOME/.local/bin/drift-status\" Codex" }] }
    ],
    "Stop": [
      { "hooks": [{ "type": "command", "command": "\"$HOME/.local/bin/drift-status\" Codex" }] }
    ],
    "SessionEnd": [
      { "hooks": [{ "type": "command", "command": "\"$HOME/.local/bin/drift-status\" Codex" }] }
    ]
  }
}
```

Turn on **Show coding activity** before **Start sharing**. Start a new session in your coding tool, then check the viewer. Updates are polled about every two seconds. An event that the coding tool does not emit will not appear.

## What is stored

The hook receives the tool’s event on standard input. It decodes only the session identifier and event name, then writes one summary per session to `~/Library/Application Support/Drift/Activity/`. A summary contains the tool, a shortened hash of the tool and session ID, the status and the update time. The hook emits no approval decision. It discards events over 2 MiB.

The phone shows up to 16 summaries from the past 12 hours. The hook removes summaries older than a day on a subsequent session start. Treat the status as the last observed event. A stale “Waiting” entry can remain if the tool exits without reporting its final state.

To stop sharing summaries, stop sharing on the Mac and turn off **Show coding activity**. Remove the hook commands from the coding tool to stop local recording. Existing summaries stay in the Activity folder until removed or aged out.
