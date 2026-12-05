import { useCallback, useEffect, useRef, useState } from 'react'
import type { FormEvent } from 'react'
import { PWA_BEARER_FALLBACK, saveDeviceToken } from '../../lib/pwa/credential'
import { fmtTimer } from '../day/timer'
import { defaultDeviceName } from './deviceName'
import './pair.css'

const codePattern = /^\d{6}$/
const rejectedCode = 'That code is wrong or has expired. Generate a new one on the Mac.'
const openApp = () => window.location.replace('/')

export default function Pair() {
  const code = new URLSearchParams(window.location.search).get('c') ?? ''
  return <PairForm initialCode={code} onPaired={openApp} />
}

export function PairForm({ initialCode, onPaired }: { initialCode: string; onPaired: () => void }) {
  const [code, setCode] = useState(initialCode)
  const [deviceName, setDeviceName] = useState(() => defaultDeviceName(navigator))
  const [error, setError] = useState('')
  const [pending, setPending] = useState(false)
  const [retryUntil, setRetryUntil] = useState(0)
  const [now, setNow] = useState(Date.now)
  const autoSubmitted = useRef(false)
  const remaining = Math.max(0, Math.ceil((retryUntil - now) / 1000))

  const lockedOut = remaining > 0

  const pair = useCallback(async (value: string, name: string) => {
    setError('')
    setPending(true)
    const headers: Record<string, string> = { 'Content-Type': 'application/json', 'X-Ledge': '1' }
    if (PWA_BEARER_FALLBACK) headers['X-Ledge-Bearer'] = '1'
    try {
      const res = await fetch('/lan/pair', {
        method: 'POST',
        credentials: 'same-origin',
        headers,
        body: JSON.stringify({ code: value, deviceName: name }),
      })
      if (res.status === 403) {
        setError(rejectedCode)
        return
      }
      if (res.status === 429) {
        const raw = Number(res.headers.get('Retry-After'))
        const seconds = Number.isFinite(raw) && raw > 0 ? raw : 600
        const current = Date.now()
        setNow(current)
        setRetryUntil(current + seconds * 1000)
        return
      }
      if (!res.ok) {
        setError("Couldn't pair with Ledge")
        return
      }
      const result = await res.json() as { ok?: boolean; data?: { token?: string } }
      if (result.ok !== true) {
        setError("Couldn't pair with Ledge")
        return
      }
      if (typeof result.data?.token === 'string' && PWA_BEARER_FALLBACK) {
        saveDeviceToken(result.data.token)
      }
      onPaired()
    } catch {
      setError("Can't reach Ledge")
    } finally {
      setPending(false)
    }
  }, [onPaired])

  useEffect(() => {
    if (!initialCode || autoSubmitted.current) return
    autoSubmitted.current = true
    if (codePattern.test(initialCode)) void pair(initialCode, defaultDeviceName(navigator))
    else setError(rejectedCode)
  }, [initialCode, pair]) // Submit the URL code once, even when Strict Mode repeats effects.

  useEffect(() => {
    if (!lockedOut) return
    const timer = window.setInterval(() => setNow(Date.now()), 1000)
    return () => window.clearInterval(timer)
  }, [retryUntil, lockedOut])

  function submit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!pending && Date.now() >= retryUntil && codePattern.test(code) && deviceName.trim()) {
      void pair(code, deviceName.trim())
    }
  }

  return (
    <main id="pair" className="on">
      <form className="ledge-pair-form" onSubmit={submit}>
        <h1>Pair with Ledge</h1>
        <p>Enter the six-digit code shown in iPad Access on your Mac.</p>
        <label>
          Pairing code
          <input
            type="text"
            inputMode="numeric"
            autoComplete="one-time-code"
            maxLength={6}
            value={code}
            onChange={(event) => setCode(event.target.value.replace(/\D/g, '').slice(0, 6))}
          />
        </label>
        <label>
          Device name
          <input type="text" maxLength={80} value={deviceName} onChange={(event) => setDeviceName(event.target.value)} />
        </label>
        {error && <p role="alert">{error}</p>}
        {lockedOut && <p role="status">Too many attempts. Try again in {fmtTimer(remaining)}</p>}
        <button type="submit" className="on" disabled={pending || lockedOut || !codePattern.test(code) || !deviceName.trim()}>
          {pending ? 'Pairing…' : 'Pair'}
        </button>
      </form>
    </main>
  )
}
