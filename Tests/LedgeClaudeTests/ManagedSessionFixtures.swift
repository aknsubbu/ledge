import Foundation

/// Verified CLI outputs on macOS arm64, 2026-12-01 (`claude --version`: `2.1.334 (Claude Code)`):
///
/// `claude --help` (relevant options & commands):
/// - Usage: `claude [options] [command] [prompt]`
/// - `--bg, --background`: "Start the session in the background and return immediately. Prints the id that `claude attach`, `logs`, `stop` and `rm` take; `claude agents` lists them. With --resume <session-id>, continues that session in the background under the same ID, or starts a copy and says so when the session is already running"
/// - `-r, --resume [value]`: "Resume a conversation by session ID or name, or pick from a list (optionally with a search term)"
/// - Commands: `agents [options]`, `attach <id|name>`, `logs <id|name>`, `rm <id>`, `stop|kill <id>`
///
/// `claude agents --help`:
/// - Usage: `claude agents [options]`
/// - `--all`: "With --json: also include completed background sessions"
/// - `--cwd <path>`: "Show only background sessions started under <path>"
/// - `--json`: "Print active sessions (interactive and background) as a JSON array and exit (for scripts; works without a terminal)"
///
/// Status strings observed in `claude agents --json --all --cwd <path>`:
/// - Interactive entries use `"status"` (e.g. `"idle"`) and `"kind": "interactive"`
/// - Background entries use `"state"` (e.g. `"done"`) and `"kind": "background"`
/// - `startedAt` is Unix milliseconds (e.g. `1796184184427`).
enum ManagedSessionFixtures {
    /// Observed stdout from `claude --bg` on 2026-12-01.
    static let bgStartStdout = """
    Starting background service…
    backgrounded · d440e3c3 (idle — send a prompt to start)
      claude agents             list sessions
      claude attach d440e3c3    open in this terminal
      claude logs d440e3c3      show recent output
      claude stop d440e3c3      stop this session
    """

    static let expectedBgSessionId = "d440e3c3"

    /// Scrubbed `claude agents --json --all --cwd /Users/me/Dev/ledge` output observed on 2026-12-01.
    static let agentsJsonMixed = """
    [
      {
        "pid": 82242,
        "cwd": "/Users/me/Dev/ledge",
        "kind": "interactive",
        "startedAt": 1795716845312,
        "sessionId": "ef9389e7-c773-4f5b-898a-eaa90507d812",
        "name": "ledge-4a",
        "status": "idle"
      },
      {
        "id": "d440e3c3",
        "cwd": "/Users/me/Dev/ledge",
        "kind": "background",
        "startedAt": 1796184184427,
        "sessionId": "d440e3c3-b4ea-4b6b-b484-987ba71bb781",
        "state": "done"
      }
    ]
    """

    /// Background entries covering all mapped states plus an unknown state fallback.
    static let agentsJsonAllStates = """
    [
      {
        "id": "bg-run1",
        "cwd": "/Users/me/Dev/ledge",
        "kind": "background",
        "startedAt": 1796184184427,
        "sessionId": "11111111-1111-1111-1111-111111111111",
        "state": "running"
      },
      {
        "id": "bg-need1",
        "cwd": "/Users/me/Dev/ledge",
        "kind": "background",
        "startedAt": 1796184185,
        "sessionId": "22222222-2222-2222-2222-222222222222",
        "state": "needs-input"
      },
      {
        "id": "bg-done1",
        "cwd": "/Users/me/Dev/ledge",
        "kind": "background",
        "startedAt": 1796184186000,
        "sessionId": "33333333-3333-3333-3333-333333333333",
        "state": "done"
      },
      {
        "id": "bg-unk1",
        "cwd": "/Users/me/Dev/ledge",
        "kind": "background",
        "startedAt": 1796184187000,
        "sessionId": "44444444-4444-4444-4444-444444444444",
        "state": "paused-something-new"
      }
    ]
    """

    /// Observed `claude agents --json --all --cwd /Users/me/Dev/ledge/spikes/sandbox` output on 2026-12-01.
    static let agentsJsonEmpty = "[]"
}
