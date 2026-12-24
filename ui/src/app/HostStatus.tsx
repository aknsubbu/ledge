import { AccessToggle, setIpadAccess } from '../screens/settings/ipad/AccessToggle'
import { useSlice } from '../store/store'
import { useUi } from '../store/ui'
import { hostStatus } from './statusText'

export function HostStatus() {
  const settings = useSlice('settings').data
  const lan = useSlice('lan').data
  const devices = useSlice('appinfo').data?.connectedDevices
  const showSection = useUi((s) => s.showSettingsSection)
  if (!settings) return null
  const mode = settings.ui.mode
  const { tone, text } = hostStatus(mode, devices)

  function pair() {
    showSection('ipad')
    if (mode === 'window') void setIpadAccess(true)
  }

  return (
    <header className="host-strip">
      <span className={`host-dot ${tone}`} aria-hidden="true" />
      <span className="host-status" role="status">{text}</span>
      <AccessToggle settings={settings} lan={lan} />
      <button type="button" onClick={pair}>Pair iPad</button>
    </header>
  )
}
