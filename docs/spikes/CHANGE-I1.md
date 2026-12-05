# CHANGE-I1 — Register the app test target

W4 I1 requires `swift test --filter LedgeAppTests`. The T0.3 manifest has an executable `LedgeApp` target and no test target for it. I1 adds one `.testTarget` entry in the frozen `Package.swift`. It tests the app and uses existing service modules for its startup fixtures. The production dependency graph and API contract stay as declared at T0.3.

The audit uses temporary Ledge paths and substitute permissions, server scan, weather, clipboard, media and installer dependencies. Some older service constructors are module-internal, including B1/B2/B4/B6 and C6. The startup audit measures these services with their existing constructors. An exhaustive throwing- or hanging-adapter audit for every service needs follow-up from the owners of those adapters.

The virgin-TCC integration script derives the expected snapshot keys from the 25 existing slice schemas. It reports any mismatches for the owning service before release.

## Shutdown defect found during verification

The initial audit hit an uncaught `NSInvalidArgumentException` (`NSConcreteTask terminationStatus: task still running`) in `LedgeCore.ProcessCommandRunner.run` when cancelling a startup scan through either B3's `LsofPortTable` or B4's `SystemGit`. The test now substitutes a throwing port reader and gives the repo scanner an empty root list. This was reported to the orchestrator for a shared process-runner fix.
