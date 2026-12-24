import type { SettingsSlice } from '../contract'

export type HostStatusTone = 'off' | 'none' | 'view' | 'on'

// What the Mac window says about the iPad. Only paired devices are counted, and only one with control access can
// answer an approval.
export function hostStatus(
  mode: SettingsSlice['ui']['mode'],
  devices?: { control: number; view: number },
): { tone: HostStatusTone; short: string; text: string } {
  if (mode === 'window') return { tone: 'off', short: 'iPad off', text: 'iPad access is off' }
  const control = devices?.control ?? 0
  const total = control + (devices?.view ?? 0)
  if (total === 0) return { tone: 'none', short: 'No iPad', text: 'No iPad connected · approvals go to the terminal' }
  if (control === 0) return { tone: 'view', short: 'View only', text: 'iPad connected, view only · approvals go to the terminal' }
  return total === 1 ? { tone: 'on', short: 'iPad on', text: 'iPad connected' }
    : { tone: 'on', short: `${total} devices`, text: `${total} devices connected` }
}
