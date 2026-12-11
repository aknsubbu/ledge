import type { SettingsDraft } from '../draft'

export function TlsPanel({ d, warn }: { d: SettingsDraft; warn: boolean }) {
  return (
    <div className="row">
      <h3>HTTPS</h3>
      {warn && (
        <p className="ipad-tls-warning" data-testid="lan-tls-warning">
          Traffic on this network is not encrypted — use a trusted network or enable HTTPS
        </p>
      )}
      {d.draft.lan && (
        <form className="ipad-tls-form" onSubmit={(event) => { event.preventDefault(); void d.save(true) }}>
          <label className="fld">
            Certificate path
            <input type="text" value={d.https.certPath} onChange={(event) => d.setHttps('certPath', event.target.value)} />
          </label>
          <label className="fld">
            Key path
            <input type="text" value={d.https.keyPath} onChange={(event) => d.setHttps('keyPath', event.target.value)} />
          </label>
          <label className="fld">
            Additional hostnames
            <input type="text" value={d.https.hostnames} onChange={(event) => d.setHttps('hostnames', event.target.value)} />
          </label>
          <p className="m">Use tailscale cert or mkcert to create a certificate. HTTPS enables native screen wake lock where supported.</p>
          {d.httpsInvalid && <p role="alert" className="serr">Enter both paths, or leave both empty.</p>}
          <button type="submit" disabled={d.saving || !d.httpsDirty || d.httpsInvalid}>Save HTTPS settings</button>
        </form>
      )}
    </div>
  )
}
