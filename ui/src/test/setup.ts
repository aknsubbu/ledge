import { cleanup } from '@testing-library/react'
import { afterEach, vi } from 'vitest'

// Pinned before any Date use so fmtClock is deterministic.
process.env.TZ = 'UTC'

afterEach(() => {
  cleanup()
  vi.unstubAllGlobals()
  vi.useRealTimers()
})
