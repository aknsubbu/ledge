import { cleanup } from '@testing-library/react'
import { afterAll, afterEach, vi } from 'vitest'

// Pinned before any Date use so fmtClock is deterministic.
process.env.TZ = 'UTC'

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.useRealTimers()
})

// Home imports widget modules lazily. A test file can finish before they load, and tearing the environment down
// under a pending import fails the run even though every test passed.
afterAll(async () => {
  await vi.dynamicImportSettled()
})
