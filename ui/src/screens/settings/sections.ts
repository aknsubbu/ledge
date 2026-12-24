import type { ComponentType } from 'react'
import type { SettingsSlice } from '../../contract'
import { IPadAccess } from './ipad/IPadAccess'
import type { SettingsDraft } from './draft'
import { Approval } from './sections/Approval'
import { City } from './sections/City'
import { ClaudeSection } from './sections/ClaudeSection'
import { Countdown } from './sections/Countdown'
import { Dock } from './sections/Dock'
import { Display } from './sections/Display'
import { General } from './sections/General'
import { PermissionsSection } from './sections/PermissionsSection'
import { PinnedServers } from './sections/PinnedServers'
import { ScanRoots } from './sections/ScanRoots'
import { Shortcuts } from './sections/Shortcuts'
import { Templates } from './sections/Templates'

type SectionDef = {
  id: string
  title: string
  group: string
  icon: string
  color: string
  fields: (keyof SettingsSlice)[]
  Component: ComponentType<{ d: SettingsDraft }>
}

export const sections: SectionDef[] = [
  { id: 'general', title: 'General', group: 'General', color: 'indigo', icon: 'M12 9a3 3 0 1 0 0 6 3 3 0 0 0 0-6z M12 3v3 M12 18v3 M3 12h3 M18 12h3 M5.6 5.6l2.1 2.1 M16.3 16.3l2.1 2.1 M18.4 5.6l-2.1 2.1 M7.7 16.3l-2.1 2.1', fields: ['launchAtLogin', 'notifications'], Component: General },
  { id: 'permissions', title: 'Permissions', group: 'Access', color: 'green', icon: 'M12 3 4 6v6c0 4 4 7 8 9 4-2 8-5 8-9V6z M8.5 12l2.5 2.5 4.5-5', fields: [], Component: PermissionsSection },
  { id: 'ipad', title: 'iPad access', group: 'Access', color: 'blue', icon: 'M6 3h12a1 1 0 0 1 1 1v16a1 1 0 0 1-1 1H6a1 1 0 0 1-1-1V4a1 1 0 0 1 1-1z M11 18h2', fields: ['lan'], Component: IPadAccess },
  { id: 'claude', title: 'AI tools', group: 'Tools', color: 'purple', icon: 'm12 3 2.3 6.7L21 12l-6.7 2.3L12 21l-2.3-6.7L3 12l6.7-2.3z', fields: [], Component: ClaudeSection },
  { id: 'approval', title: 'Approval', group: 'Tools', color: 'orange', icon: 'M4 6h16v11h-8l-5 4v-4H4z m4 5 3 3 5-6', fields: ['approvalTimeoutSec', 'onApprovalTimeout'], Component: Approval },
  { id: 'templates', title: 'Prompt templates', group: 'Tools', color: 'purple', icon: 'M6 3h9l4 4v14H6z M14 3v5h5 M9 12h7 M9 16h5', fields: ['promptTemplates'], Component: Templates },
  { id: 'scanRoots', title: 'Scan roots', group: 'Tools', color: 'yellow', icon: 'M3 7V5h7l2 2h9v12H3z', fields: ['scanRoots'], Component: ScanRoots },
  { id: 'pinnedServers', title: 'Pinned servers', group: 'Tools', color: 'blue', icon: 'M3 4h18v6H3z M3 14h18v6H3z M6 7h1 M6 17h1', fields: ['pinnedServers'], Component: PinnedServers },
  { id: 'display', title: 'Display', group: 'Dashboard', color: 'blue', icon: 'M3 4h18v13H3z M12 17v3 M8 21h8', fields: ['display'], Component: Display },
  { id: 'city', title: 'City', group: 'Dashboard', color: 'green', icon: 'M19 10c0 5-7 11-7 11S5 15 5 10a7 7 0 1 1 14 0Z M14 10a2 2 0 1 0-4 0 2 2 0 0 0 4 0Z', fields: ['city', 'units'], Component: City },
  { id: 'countdown', title: 'Countdown', group: 'Dashboard', color: 'red', icon: 'M4 5h16v16H4z M4 10h16 M8 3v4 M16 3v4 M10 15h4', fields: ['countdown'], Component: Countdown },
  { id: 'shortcuts', title: 'Focus shortcuts', group: 'Dashboard', color: 'indigo', icon: 'M20 14A8.5 8.5 0 0 1 10 3a9 9 0 1 0 10 11z', fields: ['focus'], Component: Shortcuts },
  { id: 'dock', title: 'Dock apps', group: 'Dashboard', color: 'orange', icon: 'M3 8h18v10H3z M7 12v2 M12 12v2 M17 12v2', fields: ['dock'], Component: Dock },
]
