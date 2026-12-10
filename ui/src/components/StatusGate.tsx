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
  /** Home widgets: redacted skeleton while loading, and the widget's name above an unavailable reason. */
  variant?: 'widget'
  /** Replaces the unavailable/error body, for widgets with their own unavailable face. */
  unavailable?: (message: string) => ReactNode
  children: (data: SliceData<K>) => ReactNode
}

// Every slice read goes through here: loading, denied, unavailable and ok-without-data never render as zero.
export function StatusGate<K extends SliceName>({ slice, kind, label, variant, unavailable, children }: Props<K>) {
  switch (slice.status) {
    case 'loading':
      if (variant === 'widget')
        return (
          <div className="skel" data-testid="gate-loading" aria-label={label}>
            <i />
            <i />
            <i />
          </div>
        )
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
      if (unavailable) return <>{unavailable(slice.message ?? 'Unavailable')}</>
      if (variant === 'widget')
        return (
          <div className="wstate">
            <div className="wstate-t">{label}</div>
            <div className="m">{slice.message ?? 'Unavailable'}</div>
          </div>
        )
      return <div className="m">{slice.message ?? 'Unavailable'}</div>
    case 'ok':
      if (slice.data === undefined) return <div className="mid">—</div>
      return <>{children(slice.data)}</>
  }
}
