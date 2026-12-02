import type { ComponentType } from 'react'
import { IPadAccess } from './ipad/IPadAccess'
import type { SettingsDraft } from './draft'
import { Approval } from './sections/Approval'
import { City } from './sections/City'
import { ClaudeSection } from './sections/ClaudeSection'
import { Dock } from './sections/Dock'
import { Display } from './sections/Display'
import { PermissionsSection } from './sections/PermissionsSection'
import { PinnedServers } from './sections/PinnedServers'
import { ScanRoots } from './sections/ScanRoots'
import { Shortcuts } from './sections/Shortcuts'
import { Templates } from './sections/Templates'

export type SectionDef = { id: string; title?: string; Component: ComponentType<{ d: SettingsDraft }> }

// Order of cards on the Settings screen. IPadAccess (L2) renders its own card, so it has no title here.
export const sections: SectionDef[] = [
  { id: 'claude', title: 'Claude Code', Component: ClaudeSection },
  { id: 'permissions', title: 'Permissions', Component: PermissionsSection },
  { id: 'ipad', Component: IPadAccess },
  { id: 'scanRoots', title: 'Scan roots', Component: ScanRoots },
  { id: 'pinnedServers', title: 'Pinned servers', Component: PinnedServers },
  { id: 'city', title: 'City', Component: City },
  { id: 'shortcuts', title: 'Focus shortcuts', Component: Shortcuts },
  { id: 'dock', title: 'Dock apps', Component: Dock },
  { id: 'display', title: 'Display', Component: Display },
  { id: 'approval', title: 'Approval', Component: Approval },
  { id: 'templates', title: 'Prompt templates', Component: Templates },
]
