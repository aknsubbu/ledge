import { StatusGate } from '../../../components/StatusGate'
import { toast, useSlice } from '../../../store/store'
import { useSettingsReadOnly, type SectionProps } from '../sections/shared'
import { DevicesList } from './DevicesList'
import { PairingPanel } from './PairingPanel'
import { ThisDevice } from './ThisDevice'
import { TlsPanel } from './TlsPanel'
import './ipad.css'

async function copy(url: string) {
  try {
    await navigator.clipboard.writeText(url)
    toast('Copied')
  } catch {
    toast("Couldn't copy the address")
  }
}

export function Addresses({ urls }: { urls?: string[] }) {
  return urls?.map((url) => (
    <div className="ipad-address" key={url}>
      <code>{url}</code>
      <button type="button" onClick={() => void copy(url)}>Copy</button>
    </div>
  ))
}

export function IPadAccess({ d }: SectionProps) {
  const lan = useSlice('lan')
  const settings = useSlice('settings')
  const remote = useSettingsReadOnly()

  return (
    <div className="ipad-access">
      {remote ? (
        <>
          <p className="m">Pairing and devices are managed on the Mac.</p>
          <ThisDevice />
        </>
      ) : (
        <>
          <Addresses urls={lan.data?.urls} />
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
