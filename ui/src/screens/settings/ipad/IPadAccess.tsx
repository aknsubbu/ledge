import { StatusGate } from '../../../components/StatusGate'
import { useSlice } from '../../../store/store'
import { useSettingsReadOnly, type SectionProps } from '../sections/shared'
import { DevicesList } from './DevicesList'
import { ModeControl } from './ModeControl'
import { PairingPanel } from './PairingPanel'
import { ThisDevice } from './ThisDevice'
import { TlsPanel } from './TlsPanel'
import './ipad.css'

export function IPadAccess({ d }: SectionProps) {
  const lan = useSlice('lan')
  const settings = useSlice('settings')
  const remote = useSettingsReadOnly()

  return (
    <div className="ipad-access">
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
          {settings.data && (
            <TlsPanel
              d={d}
              warn={lan.data?.enabled === true && lan.data.tls === false}
            />
          )}
        </>
      )}
    </div>
  )
}

export default IPadAccess
