import { StatusGate } from '../../../components/StatusGate'
import { useClient, useSlice } from '../../../store/store'
import type { SliceState } from '../../../store/types'
import { useSettingsDraft, type SettingsDraft } from '../draft'
import { DevicesList } from './DevicesList'
import { ModeControl } from './ModeControl'
import { PairingPanel } from './PairingPanel'
import { ThisDevice } from './ThisDevice'
import { TlsPanel } from './TlsPanel'
import './ipad.css'

export function isLanClient(lan: SliceState<'lan'>): boolean {
  return lan.data !== undefined && lan.data.port === undefined
}

// Settings registers this named export. The default export is also usable in isolation.
export function IPadAccess({ d }: { d?: SettingsDraft }) {
  const lan = useSlice('lan')
  const settings = useSlice('settings')
  const client = useClient()
  const remote = client.kind === 'lan' || isLanClient(lan)

  return (
    <div className="ipad-access" data-section="ipad">
      {remote ? (
        <>
          <p className="m">Display mode, pairing and devices are managed on the Mac.</p>
          <ThisDevice />
        </>
      ) : (
        <>
          {settings.data && (
            <ModeControl settings={settings.data} lan={lan.data} />
          )}
          <StatusGate slice={lan} label="LAN access">
            {(data) => (
              <>
                <PairingPanel pairing={data.pairing} enabled={data.enabled} />
                <DevicesList devices={data.devices} />
              </>
            )}
          </StatusGate>
          {settings.data && (d
            ? <TlsPanel d={d} warn={lan.data?.enabled === true && lan.data.tls === false} />
            : <StandaloneTls warn={lan.data?.enabled === true && lan.data.tls === false} />)}
        </>
      )}
    </div>
  )
}

function StandaloneTls({ warn }: { warn: boolean }) {
  const d = useSettingsDraft()
  return <TlsPanel d={d} warn={warn} />
}

export default IPadAccess
