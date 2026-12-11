import type { PermissionItem } from '../../../contract'

export function permissionStatus({ state, kind }: PermissionItem) {
  switch (state) {
    case 'granted': return { label: 'Allowed', tone: 'good' }
    case 'denied': return { label: 'Blocked', tone: 'attention' }
    case 'notDetermined': return { label: 'Not yet requested', tone: 'quiet' }
    case 'unknown':
      return kind === 'accessibility' || kind === 'screenRecording'
        ? { label: 'Access needed', tone: 'attention' }
        : { label: 'Status unavailable', tone: 'quiet' }
  }
}
