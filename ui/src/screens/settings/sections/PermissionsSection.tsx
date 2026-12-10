import { StatusGate } from '../../../components/StatusGate'
import type { PermissionKind } from '../../../contract'
import { act, useSlice } from '../../../store/store'
import { useSettingsReadOnly } from './shared'

const NAMES: Record<PermissionKind, string> = {
  calendars: 'Calendars',
  reminders: 'Reminders',
  accessibility: 'Accessibility',
  screenRecording: 'Screen Recording',
  automationTerminal: 'Automation (Terminal)',
  microphone: 'Microphone',
  speech: 'Speech Recognition',
  location: 'Location',
  notifications: 'Notifications',
}

// macOS cannot say whether these were refused or never asked, so an ungranted one reads "unknown".
const UNKNOWN_MEANS_NOT_GRANTED: PermissionKind[] = ['accessibility', 'screenRecording']

export function PermissionsSection() {
  const perms = useSlice('permissions')
  const readOnly = useSettingsReadOnly()
  return (
    <StatusGate slice={perms} label="Permissions">
      {(d) => (
        <>
          {d.items.map((p) => (
            <div className="r" key={p.kind} data-testid={`perm-${p.kind}`}>
              <span>{NAMES[p.kind]}</span>
              <span className="chip">{p.state}</span>
              {p.state === 'notDetermined' && (
                <button type="button" disabled={readOnly} onClick={() => void act('permissions.request', { kind: p.kind })}>
                  Request
                </button>
              )}
              {(p.state === 'denied' || (p.state === 'unknown' && UNKNOWN_MEANS_NOT_GRANTED.includes(p.kind))) && (
                <button type="button" disabled={readOnly} onClick={() => void act('permissions.openSettings', { kind: p.kind })}>
                  Open Settings
                </button>
              )}
            </div>
          ))}
        </>
      )}
    </StatusGate>
  )
}
