import { expect, test } from 'vitest'
import { installBearerFetch, PWA_BEARER_FALLBACK, saveDeviceToken } from './credential'

test('cookie-only mode leaves fetch untouched and does not store a received token', () => {
  expect(PWA_BEARER_FALLBACK).toBe(false)
  const originalFetch = window.fetch
  const originalStorageSize = window.localStorage.length
  saveDeviceToken('not-a-real-device-token')
  installBearerFetch(window)
  expect(window.fetch).toBe(originalFetch)
  expect(window.localStorage.length).toBe(originalStorageSize)
})
