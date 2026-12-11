import { StatusGate } from '../../../components/StatusGate'
import type { PermissionItem, PermissionKind } from '../../../contract'
import { act, useSlice } from '../../../store/store'
import { useSettingsReadOnly } from './shared'

const NAMES: Record<PermissionKind, string> = {
  calendars: 'Calendars', reminders: 'Reminders', accessibility: 'Accessibility',
  screenRecording: 'Screen Recording', automationTerminal: 'Automation (Terminal)',
  microphone: 'Microphone', speech: 'Speech Recognition', location: 'Location', notifications: 'Notifications',
}

const LABELS = { granted: 'Allowed', denied: 'Blocked', notDetermined: 'Not requested', unknown: 'Status unavailable' }

function PermissionRow({ item, readOnly }: { item: PermissionItem; readOnly: boolean }) {
  const { state, kind } = item
  // macOS cannot distinguish a refusal from a pending request for these two permissions.
  const manual = state === 'unknown' && (kind === 'accessibility' || kind === 'screenRecording')
  return (
    <div className="permission-row" data-testid={`perm-${kind}`}>
      <span>{NAMES[kind]}</span>
      <span className="permission-state" data-state={state}>{manual ? 'Check on Mac' : LABELS[state]}</span>
      {state === 'notDetermined' && (
        <button type="button" disabled={readOnly} onClick={() => void act('permissions.request', { kind })}>Request</button>
      )}
      {(state === 'denied' || manual) && (
        <button type="button" disabled={readOnly} onClick={() => void act('permissions.openSettings', { kind })}>Open Settings</button>
      )}
    </div>
  )
}

export function PermissionsSection() {
  const permissions = useSlice('permissions')
  const readOnly = useSettingsReadOnly()
  return (
    <StatusGate slice={permissions} label="Permissions">
      {({ items }) => (
        <>
          <p className="m">Manage what Ledge can access on this Mac.</p>
          {[true, false].map((blocked) => {
            const rows = items.filter((item) => (item.state === 'denied') === blocked)
            return rows.length > 0 && (
              <div key={String(blocked)} className={blocked ? 'permission-group attention' : 'permission-group'}>
                <h3>{blocked ? 'Needs attention' : 'Mac permissions'}</h3>
                <div className="permission-list">
                  {rows.map((item) => <PermissionRow key={item.kind} item={item} readOnly={readOnly} />)}
                </div>
              </div>
            )
          })}
        </>
      )}
    </StatusGate>
  )
}
