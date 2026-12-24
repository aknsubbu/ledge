import type { SettingsSlice } from '../contract'

export type HostStatusTone = 'off' | 'none' | 'view' | 'on'

// What the Mac window says about the iPad. Only paired devices are counted, and only one with control access can
// answer an approval.
export function hostStatus(
  mode: SettingsSlice['ui']['mode'],
  devices?: { control: number; view: number },
): { tone: HostStatusTone; text: string } {
  if (mode === 'window') return { tone: 'off', text: 'iPad access is off' }
  const control = devices?.control ?? 0
  const total = control + (devices?.view ?? 0)
  if (total === 0) return { tone: 'none', text: 'No iPad connected · approvals go to the terminal' }
  if (control === 0) return { tone: 'view', text: 'iPad connected, view only · approvals go to the terminal' }
  return { tone: 'on', text: total === 1 ? 'iPad connected' : `${total} devices connected` }
}
