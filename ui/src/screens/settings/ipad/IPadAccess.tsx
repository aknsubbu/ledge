import { StatusGate } from '../../../components/StatusGate'
import { toast, useSlice } from '../../../store/store'
import type { SectionProps } from '../sections/shared'
import { DevicesList } from './DevicesList'
import { HttpsPanel } from './HttpsPanel'
import { PairingPanel } from './PairingPanel'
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

  return (
    <div className="ipad-access">
      <Addresses urls={lan.data?.urls} />
      <StatusGate slice={lan} label="LAN access">
        {(data) => (
          <>
            <PairingPanel pairing={data.pairing} enabled={data.enabled} />
            <DevicesList devices={data.devices} />
            {settings.data && <HttpsPanel lan={data} ownPaths={!!d.draft.lan?.tls} />}
          </>
        )}
      </StatusGate>
      {settings.data && (
        <TlsPanel
          d={d}
          warn={lan.data?.enabled === true && lan.data.tls === false}
        />
      )}
    </div>
  )
}

export default IPadAccess
