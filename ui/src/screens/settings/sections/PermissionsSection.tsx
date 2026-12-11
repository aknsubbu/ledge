import { StatusGate } from '../../../components/StatusGate'
import type { PermissionKind } from '../../../contract'
import { act, useSlice } from '../../../store/store'
import { permissionStatus } from './permissionStatus'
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

export function PermissionsSection() {
  const perms = useSlice('permissions')
  const readOnly = useSettingsReadOnly()
  return (
    <StatusGate slice={perms} label="Permissions">
      {(d) => (
        <>
          {[...d.items].sort((a, b) => Number(permissionStatus(b).tone === 'attention') - Number(permissionStatus(a).tone === 'attention')).map((p) => (
            <div className="set-permission" key={p.kind} data-testid={`perm-${p.kind}`}>
              <span>{NAMES[p.kind]}</span>
              <span className="set-status" data-tone={permissionStatus(p).tone}>{permissionStatus(p).label}</span>
              {p.state === 'notDetermined' && (
                <button type="button" disabled={readOnly} onClick={() => void act('permissions.request', { kind: p.kind })}>
                  Request
                </button>
              )}
              {(permissionStatus(p).tone === 'attention') && (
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
