# Mock backend

`npm run dev:mock -- --scenario=default --port=47822` serves the UI HTTP surface from
`contracts/fixtures` with no auth. It is for UI development and tests only.

Options: `--scenario=<default|needsYou|denied|empty|lanView>` (files in `scenarios/`, each maps
slice name to fixture variant; unknown names exit non-zero), `--port=<n>` (0 picks a free port),
`--tick` (random-walks `system` CPU and cycles the first Claude session status every 20 s).

Routes: `GET /api/snapshot`, `GET /api/events` (SSE, `: ping` every 15 s), `POST /api/actions/<name>`,
`GET /__log` (every action received, for assertions), and static files from `ui/dist` (the Vite
proxy is not implemented).

Stateful actions: `claude.decide` (approval must be `pending`, else `invalidState`), `reminders.toggle`,
`audio.setVolume`, `layout.set`, `timer.start|pause|reset`. All other known actions return their
response fixture and are logged. Every mutation bumps `rev`, sets `updatedAt` and broadcasts a
`slice` event.
