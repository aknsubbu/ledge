import { StatusGate } from '../../components/StatusGate'
import { useClient, useSlice } from '../../store/store'
import { useSettingsDraft } from './draft'
import { sections } from './sections'
import './settings.css'

export default function Screen() {
  const settings = useSlice('settings')
  const readOnly = useClient().kind === 'lan'

  return (
    <section id="settings" className="on" data-screen="settings">
      <StatusGate slice={settings} label="Settings">
        {() => <SettingsBody readOnly={readOnly} />}
      </StatusGate>
    </section>
  )
}

function SettingsBody({ readOnly }: { readOnly: boolean }) {
  const d = useSettingsDraft()

  return (
    <>
      <div className="set-head r">
        <div className="l">Settings</div>
        <div className="r">
          {readOnly && <span className="m">Change settings on the Mac</span>}
          <button
            type="button"
            className="on"
            disabled={readOnly || !d.dirty || d.errors.length > 0}
            onClick={() => void d.save()}
          >
            Save
          </button>
        </div>
      </div>
      <fieldset className="set-grid" disabled={readOnly}>
        {sections.map(({ id, title, Component }) =>
          title ? (
            <div key={id} className="w" data-section={id}>
              <h2>{title}</h2>
              <Component d={d} />
            </div>
          ) : (
            <Component key={id} d={d} />
          ),
        )}
      </fieldset>
    </>
  )
}
