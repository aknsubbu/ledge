import { useEffect, useState } from 'react'
import type { LanPairing } from '../../../contract'
import { act } from '../../../store/store'
import { fmtTimer } from '../../day/timer'

export function formatCode(code: string): string {
  return /^\d{6}$/.test(code) ? `${code.slice(0, 3)} ${code.slice(3)}` : code
}

export function PairingPanel({ pairing, enabled }: { pairing?: LanPairing; enabled: boolean }) {
  const [scope, setScope] = useState<LanPairing['scope']>('control')
  const [busy, setBusy] = useState(false)

  async function pairingAction(name: 'lan.pairing.start' | 'lan.pairing.cancel') {
    setBusy(true)
    try {
      await act(name, name === 'lan.pairing.start' ? { scope } : {})
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="row">
      <h3>Device pairing</h3>
      {pairing && <PairingOffer key={pairing.qrAssetId} pairing={pairing} />}
      <fieldset className="ipad-options" role="radiogroup" aria-label="Device access" disabled={!enabled || busy}>
        <label>
          <input type="radio" name="ledge-pair-scope" checked={scope === 'control'} onChange={() => setScope('control')} />
          Control
        </label>
        <label>
          <input type="radio" name="ledge-pair-scope" checked={scope === 'view'} onChange={() => setScope('view')} />
          View only
        </label>
      </fieldset>
      <div className="ipad-actions">
        <button type="button" className="on" disabled={!enabled || busy} onClick={() => void pairingAction('lan.pairing.start')}>
          Pair a device
        </button>
        {pairing && (
          <button type="button" disabled={busy} onClick={() => void pairingAction('lan.pairing.cancel')}>Cancel</button>
        )}
      </div>
    </div>
  )
}

function PairingOffer({ pairing }: { pairing: LanPairing }) {
  const [now, setNow] = useState(Date.now)
  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), 1_000)
    return () => window.clearInterval(timer)
  }, [])
  const remaining = Math.ceil(pairing.expiresAt - now / 1000)
  if (remaining <= 0) return <p className="m">Code expired</p>

  return (
    <div className="ipad-offer">
      <img alt="Pairing QR code" src={`/api/assets/qr/${encodeURIComponent(pairing.qrAssetId)}`} />
      <div>
        <p className="m">Scan with your iPad or enter this code.</p>
        <div className="ipad-code">{formatCode(pairing.code)}</div>
        <span className="m" aria-label="Time left">{fmtTimer(remaining)}</span>
      </div>
    </div>
  )
}
