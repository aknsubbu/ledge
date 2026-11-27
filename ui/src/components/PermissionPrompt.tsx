import type { PermissionKind } from '../contract'
import { act } from '../store/store'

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

export function PermissionPrompt({ kind, message }: { kind?: PermissionKind; message?: string }) {
  return (
    <div className="m">
      {message && <div>{message}</div>}
      {kind && (
        <>
          <div>{PERMISSION_COPY[kind]}</div>
          <button type="button" className="t" onClick={() => void act('permissions.request', { kind })}>
            Grant access
          </button>
        </>
      )}
    </div>
  )
}
