import { useLayoutEffect, useRef, useState } from 'react'
import { StatusGate } from '../../components/StatusGate'
import { useStageViewport } from '../../lib/pwa/viewport'
import { useSlice } from '../../store/store'
import { useSettingsDraft } from './draft'
import { groups, sections, type SectionDef } from './sections'
import { useConnections } from './sections/connections'
import { useSettingsReadOnly } from './sections/shared'
import './settings.css'

export default function Screen() {
  const settings = useSlice('settings')
  const { scale } = useStageViewport()
  return (
    <section id="settings" className="on" data-screen="settings" aria-label="Settings">
      <div className="set-body" style={{ zoom: 1 / Math.min(scale || 1, 1) }}>
        <StatusGate slice={settings} label="Settings">{() => <SettingsBody />}</StatusGate>
      </div>
    </section>
  )
}

function Icon({ path }: { path: string }) {
  return <svg aria-hidden="true" viewBox="0 0 24 24"><path d={path} /></svg>
}

function SettingsBody() {
  const d = useSettingsDraft()
  const permissions = useSlice('permissions')
  const lan = useSlice('lan')
  const readOnly = useSettingsReadOnly()
  const connections = useConnections(readOnly)
  const state = { draft: d.draft, permissions, lan, readOnly, connections }
  const [active, select] = useState<SectionDef>()
  const previous = useRef<SectionDef>(undefined)
  const backButton = useRef<HTMLButtonElement>(null)
  const grid = useRef<HTMLDivElement>(null)
  useLayoutEffect(() => {
    if (active) backButton.current?.focus()
    else if (previous.current) grid.current?.querySelector<HTMLButtonElement>(`[data-category="${previous.current.id}"]`)?.focus()
    previous.current = active
  }, [active])

  const status = readOnly ? 'Change settings on the Mac' : d.saving ? 'Saving…' : d.dirty ? 'Unsaved changes' : 'All changes saved'
  const statusTone = readOnly || d.saving ? 'quiet' : d.dirty ? 'attention' : 'good'
  return (
    <>
      <header className="set-head">
        <div className="set-heading">
          {active && <button className="set-back" type="button" aria-label="Back" ref={backButton} onClick={() => select(undefined)}>
            <Icon path="m14 6-6 6 6 6" /> Back
          </button>}
          <h1>{active?.title ?? 'Settings'}</h1>
        </div>
        <div className="set-save">
          <span role="status" className="set-status" data-tone={statusTone}>{status}</span>
          <button type="button" disabled={readOnly || !d.dirty || d.saving} onClick={d.discard}>Discard</button>
          <button className="set-primary" type="button" disabled={readOnly || !d.dirty || !!d.errors.length || d.saving} onClick={() => void d.save()}>Save</button>
        </div>
      </header>
      {active ? (
        <div className="set-detail" key={active.id}>
          <fieldset className="set-fields" aria-label={active.title} disabled={d.saving || (readOnly && active.id !== 'ipad')} data-section={active.id}>
            <active.Component d={d} connections={connections} />
          </fieldset>
        </div>
      ) : (
        <div className="set-overview" ref={grid}>
          {groups.map((group) => (
            <div className="set-group" key={group} data-group={group}>
              <h2>{group}</h2>
              <div className="set-grid">
                {sections.filter((s) => s.group === group).map((s) => {
                  const invalid = d.errors.some((error) => s.fields?.includes(error.path.split('/')[1] ?? ''))
                  const attention = invalid || s.attention?.(state)
                  const summary = invalid ? 'Check highlighted fields' : s.summary(state)
                  return (
                    <button key={s.id} type="button" className="set-tile" data-category={s.id} data-attention={attention || undefined} onClick={() => select(s)}>
                      <span className="set-glyph"><Icon path={s.icon} /></span>
                      <span className="set-chevron"><Icon path="m9 6 6 6-6 6" /></span>
                      <span className="set-tile-title">{s.title}</span>
                      <span className="set-summary" title={summary}>{summary}</span>
                    </button>
                  )
                })}
              </div>
            </div>
          ))}
        </div>
      )}
    </>
  )
}
