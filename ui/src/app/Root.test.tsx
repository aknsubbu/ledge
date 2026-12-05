import { render, screen } from '@testing-library/react'
import { expect, test, vi } from 'vitest'
import { Root } from './Root'

test('on /pair renders Pair without starting the store or any request', async () => {
  window.history.replaceState(null, '', '/pair')
  const fetchSpy = vi.fn()
  vi.stubGlobal('fetch', fetchSpy)
  try {
    render(<Root />)
    expect(await screen.findByRole('heading', { name: 'Pair with Ledge' })).toBeTruthy()
    expect(fetchSpy).not.toHaveBeenCalled()
  } finally {
    window.history.replaceState(null, '', '/')
  }
})
