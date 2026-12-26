import { useState } from 'react'
import { useConfirm } from '../components/ConfirmDialog'
import { StatusGate } from '../components/StatusGate'
import { DevicesList } from '../screens/settings/ipad/DevicesList'
import { HttpsPanel } from '../screens/settings/ipad/HttpsPanel'
import { Addresses } from '../screens/settings/ipad/IPadAccess'
import { PairingPanel } from '../screens/settings/ipad/PairingPanel'
import { TlsPanel } from '../screens/settings/ipad/TlsPanel'
import { FoldRow, type SectionProps } from '../screens/settings/sections/shared'
import { useSlice } from '../store/store'
import { hostStatus } from './statusText'

/** The Mac window's iPad group: the access switch, who is paired, and how to reach this Mac. */
export function HostIPad({ d }: SectionProps) {
  const lan = useSlice('lan')
  const mode = useSlice('settings').data!.ui.mode
  const devices = useSlice('appinfo').data?.connectedDevices
  const confirm = useConfirm()
  const [busy, setBusy] = useState(false)
  // A failed listener or a half-entered pair is fixed in the HTTPS fields, so they open themselves.
  const broken = (lan.status !== 'ok' && lan.status !== 'loading') || d.errors.some((e) => e.path === '/lan/tls')

  // iPad access is `ui.mode`: anything but "window" keeps the network listener on.
  async function toggle(on: boolean) {
    setBusy(true)
    try {
      if (!on && lan.data?.devices?.length) {
        const yes = await confirm({ title: 'iPad clients will be disconnected', confirmLabel: 'Turn off' })
        if (!yes) return
      }
      const current = d.draft.ui.mode
      d.set('/ui/mode', !on ? 'window' : current === 'window' ? 'network' : current)
    } finally {
      setBusy(false)
    }
  }

  return (
    <div className="ipad-access settings-fields" data-section="ipad">
      <div className="r">
        <label className="ipad-switch">
          iPad access
          <input type="checkbox" role="switch" disabled={busy} checked={d.draft.ui.mode !== 'window'}
            onChange={(e) => void toggle(e.target.checked)} />
        </label>
      </div>
      <p className="m">{hostStatus(mode, devices).text}</p>
      <StatusGate slice={lan} label="LAN access">
        {(data) => (
          <>
            <DevicesList devices={data.devices} />
            <PairingPanel pairing={data.pairing} enabled={data.enabled} />
            <Addresses urls={data.urls} />
            {data.enabled && data.tls === false && (
              <p className="ipad-tls-warning" data-testid="lan-tls-warning">
                Traffic on this network is not encrypted — use a trusted network or enable HTTPS
              </p>
            )}
            <HttpsPanel lan={data} ownPaths={!!d.draft.lan?.tls} />
          </>
        )}
      </StatusGate>
      {/* Outside the gate: when the listener fails, these are what fixes it. */}
      <FoldRow title="Your own certificate" isNew={broken} wrong={broken}>
        <TlsPanel d={d} warn={false} />
      </FoldRow>
    </div>
  )
}
