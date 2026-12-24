import { useSettingsReadOnly, type SectionProps } from './shared'

export function General({ d }: SectionProps) {
  const readOnly = useSettingsReadOnly()
  return (
    <>
      <label>
        <input type="checkbox" disabled={readOnly} checked={d.draft.launchAtLogin}
          onChange={(e) => d.set('/launchAtLogin', e.target.checked)} />
        Launch at login
      </label>
      <label>
        <input type="checkbox" disabled={readOnly} checked={d.draft.notifications}
          onChange={(e) => d.set('/notifications', e.target.checked)} />
        Mac notifications
      </label>
    </>
  )
}
