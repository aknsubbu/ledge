import type { PermissionKind } from '../contract'
import { act, useSlice } from '../store/store'

export const PERMISSION_COPY: Record<PermissionKind, string> = {
  calendars: 'Grant Calendar access',
  reminders: 'Grant Reminders access',
  accessibility: 'Grant Accessibility access',
  screenRecording: 'Grant Screen Recording access',
  automationTerminal: 'Grant Automation access for Terminal',
  microphone: 'Grant Microphone access',
  speech: 'Grant Speech Recognition access',
  location: 'Grant Location access',
  notifications: 'Grant Notifications access',
}

// A denied TCC permission can only be fixed in System Settings; anything else gets the system request prompt.
export function PermissionPrompt({ kind, message }: { kind?: PermissionKind; message?: string }) {
  const perms = useSlice('permissions')
  const state = kind ? perms.data?.items.find((i) => i.kind === kind)?.state : undefined
  return (
    <div className="m perm" data-kind={kind}>
      {message && <div>{message}</div>}
      {kind && (
        <>
          <div className="perm-t">{PERMISSION_COPY[kind]}</div>
          {state === 'denied' ? (
            <button type="button" className="t" onClick={() => void act('permissions.openSettings', { kind })}>
              Open Settings
            </button>
          ) : (
            <button type="button" className="t" onClick={() => void act('permissions.request', { kind })}>
              Grant access
            </button>
          )}
        </>
      )}
    </div>
  )
}
