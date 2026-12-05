import { useState } from 'react'
import type { FormEvent } from 'react'
import type { SettingsSlice } from '../../../contract'
import { act, useStore } from '../../../store/store'

export function TlsPanel({ settings, warn }: { settings: SettingsSlice; warn: boolean }) {
  const [certPath, setCertPath] = useState(settings.lan?.tls?.certPath ?? '')
  const [keyPath, setKeyPath] = useState(settings.lan?.tls?.keyPath ?? '')
  const [hostnames, setHostnames] = useState(settings.lan?.hostnames.join(', ') ?? '')
  const [busy, setBusy] = useState(false)
  const cert = certPath.trim()
  const key = keyPath.trim()

  async function save(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    const latest = useStore.getState().slices.settings?.data as SettingsSlice | undefined
    if (!latest?.lan || Boolean(cert) !== Boolean(key)) return
    const lan = {
      ...latest.lan,
      hostnames: hostnames.split(',').map((name) => name.trim()).filter(Boolean),
    }
    if (cert && key) lan.tls = { certPath: cert, keyPath: key }
    else delete lan.tls
    setBusy(true)
    try {
      await act('settings.set', { ...latest, lan })
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="row">
      <h3>HTTPS</h3>
      {warn && (
        <p className="ipad-tls-warning" data-testid="lan-tls-warning">
          Traffic on this network is not encrypted — use a trusted network or enable HTTPS
        </p>
      )}
      {settings.lan && (
        <form className="ipad-tls-form" onSubmit={(event) => void save(event)}>
          <label className="fld">
            Certificate path
            <input type="text" value={certPath} onChange={(event) => setCertPath(event.target.value)} />
          </label>
          <label className="fld">
            Key path
            <input type="text" value={keyPath} onChange={(event) => setKeyPath(event.target.value)} />
          </label>
          <label className="fld">
            Additional hostnames
            <input type="text" value={hostnames} onChange={(event) => setHostnames(event.target.value)} />
          </label>
          <p className="m">Use tailscale cert or mkcert to create a certificate. HTTPS enables native screen wake lock where supported.</p>
          <button type="submit" disabled={busy || Boolean(cert) !== Boolean(key)}>Save HTTPS settings</button>
        </form>
      )}
    </div>
  )
}
