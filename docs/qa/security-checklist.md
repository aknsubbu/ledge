# Q2 defensive checklist

Use source inspection and fixtures. The automated offline entry point is
`scripts/tests/security-check.selftest.sh`. Run Swift fixture tests with live
environment flags disabled. Runtime validation uses a fresh app and temporary
state on a Mac where local socket binds are permitted.

| ID | Expected defense and recheck |
|---|---|
| S-01 | Host and origin checks, POST marker, and authenticated API. Review `LoopbackAuth` and run `AuthTests` on a local fixture app. |
| S-02 | Private run directory, socket and token, plus same-UID peer check. Run `IngestServerTests` and `AuthTests/testTokenIsGeneratedOnceAs32HexBytesWithMode0600`. |
| S-03 | Prompt, approval and clipboard fixture contents stay out of persisted state and logs. Review publishers and storage, then verify with an isolated sentinel and logs. |
| S-04 | Terminal text validation, exact target and no action-supplied server command. Run `TerminalValidationTests`, `TerminalServiceTests`, and `ServerServiceTests/testRestartCommandOnlyFromSettings`. |
| S-05 | Process and server stop validate identity and start time before signaling. Run `ProcessServiceTests` and `ServerServiceTests` with fake process providers. |
| S-06 | Preview and change detection, private backup, idempotent installation and clean uninstall. Run `InstallerServiceTests` on temporary fixtures. |
| S-07 | Reject ambiguous paths and prevent static reads outside the configured root. Review `RequestGuard`, `Routes` and `StaticFiles`, and run `AuthTests` and `UIServerTests`. |
| S-08 | Vendored media adapter license and documented revision. Run `scripts/security-check.sh`. |
| S-09 | Resolved Swift revisions and UI lockfile. Run `scripts/security-check.sh` and verify dependencies offline where possible. |
| S-10 | Source entitlements match S4 and release signing uses hardened runtime. Run `scripts/security-check.sh` and inspect the fresh release bundle with codesign. |
| S-11 | Session cookie is HttpOnly and SameSite=Strict. Inspect `Routes` and run the session route tests. |
| S-12 | Loopback binds only to localhost and LAN binds only to approved private interfaces. Use `LANInterfaceSelectorTests`, `LANServiceTests`, and an isolated listener audit. |
| S-13 | WebView keeps the local origin, sends explicit external web links to the browser, and uses no native JS bridge or ATS exemption. Review `WebWindow` and `Info.plist`. |
| S-14 | Unavailable ingest returns no decision and wrapper preserves original stdout. Run `HookBinaryTests`, `StatuslineBinaryTests` and the I3 fixture harness. |
| LAN | Verify authentication, host, scope, loopback-only actions, redaction, pairing throttle, revoke, private address policy, and UI TLS warning. Use `LANAuthTests`, `LANPairingTests`, `LANRedactionTests`, `LANRevokeStreamTests`, `LANInterfaceSelectorTests`, and UI iPad fixture tests. |
