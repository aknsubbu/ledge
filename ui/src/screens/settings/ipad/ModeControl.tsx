import { useState } from 'react'
import { useConfirm } from '../../../components/ConfirmDialog'
import type { LanSlice, SettingsSlice } from '../../../contract'
import { act, toast, useStore } from '../../../store/store'

const modes = [
  { id: 'window', label: 'Window' },
  { id: 'network', label: 'iPad' },
  { id: 'both', label: 'Both' },
] as const

type Mode = SettingsSlice['ui']['mode']

export function ModeControl({ settings, lan }: { settings: SettingsSlice; lan?: LanSlice }) {
  const confirm = useConfirm()
  const [busy, setBusy] = useState(false)

  async function setMode(mode: Mode) {
    setBusy(true)
    try {
      if (mode === 'window' && lan?.devices?.length) {
        const yes = await confirm({ title: 'iPad clients will be disconnected', confirmLabel: 'Switch to Window' })
        if (!yes) return
      }
      const latest = useStore.getState().slices.settings?.data as SettingsSlice | undefined
      if (!latest) return
      await act('settings.set', { ...latest, ui: { ...latest.ui, mode } })
    } finally {
      setBusy(false)
    }
  }

  async function copy(url: string) {
    try {
      await navigator.clipboard.writeText(url)
      toast('Copied')
    } catch {
      toast("Couldn't copy the address")
    }
  }

  return (
    <>
      <div className="setting-line"><span>Display mode</span>
      <fieldset className="ipad-options" role="radiogroup" aria-label="Display mode" disabled={busy}>
        {modes.map(({ id, label }) => (
          <label key={id}>
            <input
              type="radio"
              name="ledge-display-mode"
              checked={settings.ui.mode === id}
              onChange={() => void setMode(id)}
            />
            {label}
          </label>
        ))}
      </fieldset></div>
      {lan?.urls?.map((url) => (
        <div className="ipad-address" key={url}>
          <code>{url}</code>
          <button type="button" onClick={() => void copy(url)}>Copy</button>
        </div>
      ))}
    </>
  )
}
