import { useEffect } from 'react'
import { ConfirmDialog } from '../components/ConfirmDialog'
import { Toast } from '../components/Toast'
import SettingsScreen from '../screens/settings'
import { startStore } from '../store/store'
import { useUi } from '../store/ui'
import { HostStatus } from './HostStatus'
import './host.css'

declare global {
  interface Window {
    /** Lets the Mac app open a settings page, e.g. from "Pair iPad…" in the menu bar. */
    ledgeShowSection?: (id: string) => boolean
  }
}

// What the Mac window shows: the iPad's status and the settings. The dashboard lives on the iPad.
export function HostView() {
  useEffect(() => {
    window.ledgeShowSection = (id) => {
      useUi.getState().showSettingsSection(id)
      return true
    }
    return () => { delete window.ledgeShowSection }
  }, [])
  return (
    <div id="host">
      <HostStatus />
      <SettingsScreen />
      <ConfirmDialog />
      <Toast />
    </div>
  )
}

export default function HostApp() {
  useEffect(() => startStore(), [])
  return <HostView />
}
