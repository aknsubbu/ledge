import { useEffect, useEffectEvent, useState, type ComponentType } from 'react'
import { StatusGate } from '../components/StatusGate'
import { useAutoSaveDraft } from '../screens/settings/autosave'
import { sections } from '../screens/settings/sections'
import { Approval } from '../screens/settings/sections/Approval'
import { City } from '../screens/settings/sections/City'
import { ClaudeSection } from '../screens/settings/sections/ClaudeSection'
import { Countdown } from '../screens/settings/sections/Countdown'
import { Display } from '../screens/settings/sections/Display'
import { Dock } from '../screens/settings/sections/Dock'
import { General } from '../screens/settings/sections/General'
import { PermissionsSection } from '../screens/settings/sections/PermissionsSection'
import { PinnedServers } from '../screens/settings/sections/PinnedServers'
import { ScanRoots } from '../screens/settings/sections/ScanRoots'
import type { SectionProps } from '../screens/settings/sections/shared'
import { Shortcuts } from '../screens/settings/sections/Shortcuts'
import { Templates } from '../screens/settings/sections/Templates'
import '../screens/settings/settings.css'
import { useSlice } from '../store/store'
import { useUi } from '../store/ui'
import { HostIPad } from './HostIPad'
import { hostStatus } from './statusText'

type Block = { id: string; heading: string; Component: ComponentType<SectionProps & { fold?: boolean }> }
type Page = { id: string; title: string; icon: string; blocks: Block[] }

// The Mac window's four groups. `icon` names the settings page whose icon and colour the group borrows.
const pages: Page[] = [
  { id: 'ipad', title: 'iPad', icon: 'ipad', blocks: [] },
  { id: 'mac', title: 'Mac', icon: 'display', blocks: [
    { id: 'general', heading: 'General', Component: General },
    { id: 'permissions', heading: 'Permissions', Component: PermissionsSection },
  ] },
  { id: 'agents', title: 'Agents', icon: 'claude', blocks: [
    { id: 'claude', heading: 'AI tools', Component: ClaudeSection },
    { id: 'approval', heading: 'Approval', Component: Approval },
    { id: 'templates', heading: 'Prompt templates', Component: Templates },
  ] },
  { id: 'dashboard', title: 'Dashboard', icon: 'dock', blocks: [
    { id: 'city', heading: 'City and units', Component: City },
    { id: 'countdown', heading: 'Countdown', Component: Countdown },
    { id: 'display', heading: 'Window map', Component: Display },
    { id: 'shortcuts', heading: 'Focus shortcuts', Component: Shortcuts },
    { id: 'dock', heading: 'Dock apps', Component: Dock },
    { id: 'scanRoots', heading: 'Scan roots', Component: ScanRoots },
    { id: 'pinnedServers', heading: 'Pinned servers', Component: PinnedServers },
  ] },
]

export function HostSettings() {
  const settings = useSlice('settings')
  return (
    <section id="settings" className="on host-settings" data-screen="settings">
      <StatusGate slice={settings} label="Settings">
        {() => <HostBody />}
      </StatusGate>
    </section>
  )
}

function HostBody() {
  const d = useAutoSaveDraft()
  const mode = useSlice('settings').data!.ui.mode
  const devices = useSlice('appinfo').data?.connectedDevices
  const blocked = useSlice('permissions').data?.items.filter((p) => p.state === 'denied').length ?? 0
  const [selected, setSelected] = useState(pages[0]!)
  const { tone, short } = hostStatus(mode, devices)

  // What is being typed is saved before its field goes away.
  function open(page: Page) {
    void d.save()
    setSelected(page)
  }

  // The Mac app asks for a page from outside React ("Pair iPad…"), possibly before this has mounted.
  const openAsked = useEffectEvent((id: string | undefined) => {
    const page = pages.find((p) => p.id === id)
    if (!page) return
    useUi.setState({ settingsSection: undefined })
    open(page)
  })
  useEffect(() => {
    const stop = useUi.subscribe((state) => openAsked(state.settingsSection))
    // Same pattern as the dashboard's settings screen: a request made before this mounted is taken on mount.
    // oxlint-disable-next-line react/set-state-in-effect
    openAsked(useUi.getState().settingsSection)
    return stop
  }, [])

  return (
    <div className="host-shell"
      onBlur={(e) => {
        // The two HTTPS paths are one setting: moving between them is not leaving it. Nor is switching to another
        // app (to copy the second path), which blurs the field but leaves it focused.
        const field = e.target as HTMLElement
        const pair = field.dataset.pair
        if (pair && (document.activeElement === field ||
            (e.relatedTarget as HTMLElement | null)?.dataset.pair === pair)) return
        void d.save()
      }}
      onKeyDown={(e) => { if (e.key === 'Enter' && e.target instanceof HTMLInputElement) void d.save() }}>
      {/* A div: the dashboard styles every <nav> as its floating bottom bar. */}
      <div role="navigation" className="host-nav" aria-label="Settings">
        {pages.map((page) => {
          const { icon, color } = sections.find((s) => s.id === page.icon)!
          const count = page.id === 'mac' ? blocked : 0
          return (
            <button key={page.id} type="button" className="host-tab" onClick={() => open(page)}
              aria-current={selected === page ? 'page' : undefined}
              aria-description={count ? `${count} blocked` : undefined}>
              <span className="category-icon" style={{ color: `var(--${color})` }} aria-hidden="true">
                <svg viewBox="0 0 24 24"><path d={icon} /></svg>
              </span>
              {page.title}
              {count > 0 && <span className="blocked-count" aria-hidden="true">{count}</span>}
            </button>
          )
        })}
        <p className="host-foot">
          <span className={`host-dot ${tone}`} aria-hidden="true" />
          <span role="status">{short}</span>
        </p>
      </div>
      <div className="host-page" key={selected.id}>
        <h1>{selected.title}</h1>
        {selected.id === 'ipad' && <HostIPad d={d} />}
        {selected.blocks.map(({ id, heading, Component }) => (
          <div className="host-block" key={id}>
            <h3>{heading}</h3>
            {/* Not disabled while saving: that would throw focus out of the next field. */}
            <fieldset className="settings-fields" data-section={id} aria-label={heading}>
              <Component d={d} fold />
            </fieldset>
          </div>
        ))}
      </div>
    </div>
  )
}
