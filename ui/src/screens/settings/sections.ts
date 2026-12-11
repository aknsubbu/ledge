import type { ComponentType } from 'react'
import type { SettingsSlice } from '../../contract'
import type { SliceState } from '../../store/types'
import type { SettingsDraft } from './draft'
import { IPadAccess } from './ipad/IPadAccess'
import { Approval } from './sections/Approval'
import { City } from './sections/City'
import { DEFAULT_CITY } from './sections/cities'
import { ClaudeSection } from './sections/ClaudeSection'
import { agents, type Connections } from './sections/connections'
import { Dock } from './sections/Dock'
import { Display } from './sections/Display'
import { PermissionsSection } from './sections/PermissionsSection'
import { permissionStatus } from './sections/permissionStatus'
import { PinnedServers } from './sections/PinnedServers'
import { ScanRoots } from './sections/ScanRoots'
import { Shortcuts } from './sections/Shortcuts'
import { Templates } from './sections/Templates'

type Overview = {
  draft: SettingsSlice
  permissions: SliceState<'permissions'>
  lan: SliceState<'lan'>
  connections: Connections
  readOnly: boolean
}
export const groups = ['Connections', 'Workspace', 'Personalization'] as const
export type SectionDef = {
  id: string
  title: string
  group: typeof groups[number]
  icon: string
  fields?: string[]
  Component: ComponentType<{ d: SettingsDraft; connections: Connections }>
  summary: (state: Overview) => string
  attention?: (state: Overview) => boolean
}
const count = (n: number, noun: string) => `${n} ${noun}${n === 1 ? '' : 's'}`
function permissionSummary({ permissions }: Overview) {
  if (permissions.status !== 'ok' || !permissions.data) {
    return permissions.status === 'loading' ? 'Checking permissions…' : 'Permissions unavailable'
  }
  const { items } = permissions.data
  const blocked = items.filter((item) => permissionStatus(item).tone === 'attention').length
  if (blocked) return blocked === 1 ? '1 permission needs attention' : `${blocked} permissions need attention`
  return `${items.filter((item) => item.state === 'granted').length} of ${items.length} allowed`
}
function toolSummary({ connections, readOnly }: Overview) {
  if (readOnly) return 'Managed on the Mac'
  const states = Object.values(connections.status)
  if (states.length < agents.length) return 'Checking connections…'
  const errors = states.filter((s) => s.error).length
  if (errors) return errors === 1 ? '1 tool needs attention' : `${errors} tools need attention`
  if (states.some((s) => s.installed === undefined)) return 'Connection status unavailable'
  return `${states.filter((s) => s.installed).length} of ${agents.length} tools connected`
}

export const sections: SectionDef[] = [
  {
    id: 'claude', title: 'AI tools', group: 'Connections', Component: ClaudeSection,
    icon: 'm8 4-5 8 5 8m8-16 5 8-5 8m-3-14-2 12',
    summary: toolSummary, attention: ({ connections, readOnly }) => !readOnly && Object.values(connections.status).some((s) => s.error),
  },
  {
    id: 'permissions', title: 'Permissions', group: 'Connections', Component: PermissionsSection,
    icon: 'M12 3 4.5 6v5c0 4.6 3.4 8.3 7.5 10 4.1-1.7 7.5-5.4 7.5-10V6z M9 12l2 2 4-4',
    summary: permissionSummary, attention: ({ permissions }) => permissions.status === 'ok'
      ? permissions.data?.items.some((p) => permissionStatus(p).tone === 'attention') === true
      : permissions.status !== 'loading',
  },
  {
    id: 'ipad', title: 'Display & iPad access', group: 'Connections', Component: IPadAccess, fields: ['lan'],
    icon: 'M5 3h14a1 1 0 0 1 1 1v16a1 1 0 0 1-1 1H5a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z M10 18h4',
    summary: ({ draft, lan, readOnly }) => {
      if (readOnly) return 'Connected to this Mac'
      if (lan.status === 'error' || lan.status === 'unavailable') return 'Network access unavailable'
      if (lan.data?.enabled && lan.data.tls === false) return 'Unencrypted network access'
      return { window: 'Mac window only', network: 'iPad access only', both: 'Mac window and iPad' }[draft.ui.mode]
    },
    attention: ({ lan, readOnly }) => !readOnly && (lan.status === 'error' || lan.status === 'unavailable' || (lan.data?.enabled === true && lan.data.tls === false)),
  },
  {
    id: 'scanRoots', title: 'Scan roots', group: 'Workspace', Component: ScanRoots, fields: ['scanRoots'],
    icon: 'M3 7V5h6l2 3h10v11H3z', summary: ({ draft }) => draft.scanRoots ? count(draft.scanRoots.length, 'folder') : 'Default folders',
  },
  {
    id: 'pinnedServers', title: 'Pinned servers', group: 'Workspace', Component: PinnedServers, fields: ['pinnedServers'],
    icon: 'M3 4h18v6H3z M3 14h18v6H3z M6 7h1m-1 10h1', summary: ({ draft }) => count(draft.pinnedServers.length, 'server'),
  },
  {
    id: 'approval', title: 'Approval', group: 'Workspace', Component: Approval, fields: ['approvalTimeoutSec', 'onApprovalTimeout'],
    icon: 'M5 4h14v12H9l-4 4z M9 10l2 2 4-5',
    summary: ({ draft }) => `${draft.approvalTimeoutSec ?? '—'}s · ${draft.onApprovalTimeout === 'deny' ? 'Auto-deny' : 'Fall back to terminal'}`,
  },
  {
    id: 'templates', title: 'Prompt templates', group: 'Workspace', Component: Templates, fields: ['promptTemplates'],
    icon: 'M6 3h9l4 4v14H6z M14 3v5h5 M9 12h7m-7 4h5', summary: ({ draft }) => count(draft.promptTemplates.length, 'template'),
  },
  {
    id: 'city', title: 'City', group: 'Personalization', Component: City, fields: ['city', 'units'],
    icon: 'M19 10c0 5-7 11-7 11S5 15 5 10a7 7 0 1 1 14 0z M14.5 10a2.5 2.5 0 1 1-5 0 2.5 2.5 0 1 1 5 0',
    summary: ({ draft }) => `${draft.city?.label || DEFAULT_CITY.label} · °${draft.units}`,
  },
  {
    id: 'display', title: 'Display', group: 'Personalization', Component: Display, fields: ['display'],
    icon: 'M3 4h18v13H3z M12 17v4m-4 0h8', summary: ({ draft }) => draft.display.target || 'Largest screen',
  },
  {
    id: 'shortcuts', title: 'Focus shortcuts', group: 'Personalization', Component: Shortcuts, fields: ['focus'],
    icon: 'M20 14a8.5 8.5 0 0 1-10-11 9 9 0 1 0 10 11z', summary: ({ draft }) => count(Object.values(draft.focus).filter(Boolean).length, 'shortcut'),
  },
  {
    id: 'dock', title: 'Dock apps', group: 'Personalization', Component: Dock, fields: ['dock'],
    icon: 'M3 8h18v11H3z M7 12v3m5-3v3m5-3v3', summary: ({ draft }) => count(draft.dock.length, 'app'),
  },
]
