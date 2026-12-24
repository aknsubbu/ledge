import { FieldError, type SectionProps } from '../sections/shared'

export function TlsPanel({ d, warn }: SectionProps & { warn: boolean }) {
  const lan = d.draft.lan
  function setPath(field: 'certPath' | 'keyPath', value: string) {
    const tls = { certPath: '', keyPath: '', ...lan?.tls, [field]: value }
    d.set('/lan/tls', tls.certPath || tls.keyPath ? tls : undefined)
  }

  return (
    <div className="row">
      <h3>HTTPS</h3>
      {warn && (
        <p className="ipad-tls-warning" data-testid="lan-tls-warning">
          Traffic on this network is not encrypted — use a trusted network or enable HTTPS
        </p>
      )}
      {lan && (
        <div className="ipad-tls-form">
          <label className="fld">
            <span>Certificate path</span>
            <input type="text" data-pair="tls" value={lan.tls?.certPath ?? ''} onChange={(event) => setPath('certPath', event.target.value)} />
          </label>
          <label className="fld">
            <span>Key path</span>
            <input type="text" data-pair="tls" value={lan.tls?.keyPath ?? ''} onChange={(event) => setPath('keyPath', event.target.value)} />
          </label>
          <label className="fld">
            <span>Additional hostnames</span>
            <input
              type="text"
              value={lan.hostnames.join(',')}
              onChange={(event) => d.set('/lan/hostnames', event.target.value === '' ? [] : event.target.value.split(','))}
            />
          </label>
          <p className="m">Use tailscale cert or mkcert to create a certificate. HTTPS enables native screen wake lock where supported.</p>
          <FieldError d={d} path="/lan/tls" />
        </div>
      )}
    </div>
  )
}
