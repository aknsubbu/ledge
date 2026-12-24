import { useState } from 'react'
import { useConfirm } from '../../../components/ConfirmDialog'
import type { LanSlice, SettingsSlice } from '../../../contract'
import { act, useStore } from '../../../store/store'

// iPad access is `ui.mode`: anything but "window" keeps the network listener on.
export async function setIpadAccess(on: boolean): Promise<void> {
  const latest = useStore.getState().slices.settings?.data as SettingsSlice | undefined
  if (!latest) return
  const mode = !on ? 'window' : latest.ui.mode === 'window' ? 'network' : latest.ui.mode
  await act('settings.set', { ...latest, ui: { ...latest.ui, mode } })
}

export function AccessToggle({ settings, lan }: { settings: SettingsSlice; lan?: LanSlice }) {
  const confirm = useConfirm()
  const [busy, setBusy] = useState(false)

  async function toggle(on: boolean) {
    setBusy(true)
    try {
      if (!on && lan?.devices?.length) {
        const yes = await confirm({ title: 'iPad clients will be disconnected', confirmLabel: 'Turn off' })
        if (!yes) return
      }
      await setIpadAccess(on)
    } finally {
      setBusy(false)
    }
  }

  return (
    <label className="ipad-switch">
      <input type="checkbox" role="switch" disabled={busy} checked={settings.ui.mode !== 'window'}
        onChange={(e) => void toggle(e.target.checked)} />
      iPad access
    </label>
  )
}
