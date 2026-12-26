import { Fragment, useEffect, useRef, useState } from 'react'
import { StatusGate } from '../../components/StatusGate'
import { useSlice } from '../../store/store'
import { useUi } from '../../store/ui'
import { useSettingsDraft } from './draft'
import { ThisDevice } from './ipad/ThisDevice'
import { sections } from './sections'
import { useSettingsReadOnly } from './sections/shared'
import './settings.css'

export default function Screen() {
  const settings = useSlice('settings')
  // The Mac refuses every settings change from a paired device, so it gets only what is its own.
  const paired = useSettingsReadOnly()
  return (
    <section id="settings" className="on" data-screen="settings">
      {paired ? <PairedSettings /> : (
        <StatusGate slice={settings} label="Settings">
          {() => <SettingsBody />}
        </StatusGate>
      )}
    </section>
  )
}

function PairedSettings() {
  return (
    <div className="settings-paired">
      <h1>Settings</h1>
      <div className="ipad-access">
        <ThisDevice />
        <p className="m">Change other settings on the Mac.</p>
      </div>
    </div>
  )
}

function SettingsBody() {
  const d = useSettingsDraft()
  const permissions = useSlice('permissions')
  const blocked = permissions.data?.items.filter((p) => p.state === 'denied').length ?? 0
  const [selected, select] = useState(sections[0]!)
  const [detailOpen, setDetailOpen] = useState(false)
  useEffect(() => {
    // The Mac app asks for a page from outside React ("Pair iPad…"), possibly before this screen has mounted.
    const open = (id: string | undefined) => {
      const item = sections.find((section) => section.id === id)
      if (!item) return
      useUi.setState({ settingsSection: undefined })
      select(item)
      setDetailOpen(true)
    }
    const stop = useUi.subscribe((state) => open(state.settingsSection))
    open(useUi.getState().settingsSection)
    return stop
  }, [])
  const title = useRef<HTMLHeadingElement>(null)
  const currentButton = useRef<HTMLButtonElement>(null)
  const { Component } = selected
  const status = d.saving ? 'Saving…' :
    d.dirty ? (d.errors.length ? 'Unsaved changes · Check highlighted fields' : 'Unsaved changes') : 'All changes saved'

  return (
    <div className="settings-shell" data-detail={detailOpen}>
      <aside className="settings-sidebar">
        <h1>Settings</h1>
        <div role="navigation" aria-label="Settings categories" className="category-list">
          {sections.map((item, i) => {
            const dirty = item.fields.some((field) => d.changed.includes(field))
            const invalid = d.errors.some((error) => item.fields.some((field) => error.path.split('/')[1] === field))
            const count = item.id === 'permissions' ? blocked : 0
            const note = [count && `${count} blocked`, dirty && 'Unsaved changes', invalid && 'Check fields'].filter(Boolean).join(', ')
            return (
              <Fragment key={item.id}>
                {sections[i - 1]?.group !== item.group && <h2 className="category-group">{item.group}</h2>}
                <button type="button" className="category" aria-current={selected === item ? 'page' : undefined}
                  ref={selected === item ? currentButton : undefined} aria-description={note || undefined}
                  onClick={() => {
                    select(item)
                    setDetailOpen(true)
                    requestAnimationFrame(() => title.current?.focus())
                  }}>
                  <span className="category-icon" style={{ color: `var(--${item.color})` }} aria-hidden="true">
                    <svg viewBox="0 0 24 24"><path d={item.icon} /></svg>
                  </span>
                  {item.title}
                  {count > 0 && <span className="blocked-count" aria-hidden="true">{count}</span>}
                  {dirty && <span className={invalid ? 'edit-mark invalid' : 'edit-mark'} aria-hidden="true" />}
                </button>
              </Fragment>
            )
          })}
        </div>
      </aside>
      <div className="settings-detail">
        <header className="detail-heading">
          <button type="button" className="category-back" onClick={() => {
            setDetailOpen(false)
            requestAnimationFrame(() => currentButton.current?.focus())
          }}><span aria-hidden="true">‹</span> Back</button>
          <h2 ref={title} tabIndex={-1}>{selected.title}</h2>
        </header>
        <div className="category-body" key={selected.id}>
          <fieldset data-section={selected.id} className="settings-fields" aria-label={selected.title}
            disabled={d.saving}>
            <Component d={d} />
          </fieldset>
        </div>
      </div>
      <footer className="settings-save">
        <span
          role="status"
          className={d.dirty ? (d.errors.length ? 'draft-state changed invalid' : 'draft-state changed') : 'draft-state'}
        >
          {status}
        </span>
        <button type="button" disabled={!d.dirty || d.saving} onClick={d.discard}>Discard</button>
        <button type="button" className="save-primary" disabled={!d.dirty || d.saving || d.errors.length > 0}
          onClick={() => void d.save()}>Save</button>
      </footer>
    </div>
  )
}
