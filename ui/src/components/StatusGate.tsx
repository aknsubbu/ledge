import type { ReactNode } from 'react'
import type { PermissionKind } from '../contract'
import type { SliceData, SliceName, SliceState } from '../store/types'
import { PermissionPrompt } from './PermissionPrompt'

// Which TCC permission gates a slice; callers pass it as `kind`.
export const SLICE_PERMISSION: Partial<Record<SliceName, PermissionKind>> = {
  calendar: 'calendars',
  reminders: 'reminders',
  windows: 'accessibility',
}

type Props<K extends SliceName> = {
  slice: SliceState<K>
  kind?: PermissionKind
  label?: string
  children: (data: SliceData<K>) => ReactNode
}

// Every slice read goes through here: loading, denied, unavailable and ok-without-data never render as zero.
export function StatusGate<K extends SliceName>({ slice, kind, label, children }: Props<K>) {
  switch (slice.status) {
    case 'loading':
      return (
        <div className="m" data-testid="gate-loading" aria-label={label}>
          Loading…
        </div>
      )
    case 'denied':
      return <PermissionPrompt kind={kind} message={slice.message} />
    case 'unavailable':
    case 'error':
      // Calendar and Reminders report a permission never asked for as unavailable "Grant access".
      if (kind && slice.message === 'Grant access') return <PermissionPrompt kind={kind} />
      return <div className="m">{slice.message ?? 'Unavailable'}</div>
    case 'ok':
      if (slice.data === undefined) return <div className="mid">—</div>
      return <>{children(slice.data)}</>
  }
}
