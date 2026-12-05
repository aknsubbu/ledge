import { StatusGate } from '../../components/StatusGate'
import { useClient, useSlice } from '../../store/store'
import { useSettingsDraft } from './draft'
import { isLanClient } from './ipad/IPadAccess'
import { sections } from './sections'
import './settings.css'

export default function Screen() {
  const settings = useSlice('settings')
  const lan = useSlice('lan')
  const readOnly = useClient().kind === 'lan' || isLanClient(lan)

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
      <div className="set-grid">
        {sections.map(({ id, title, Component }) =>
          title ? (
            <fieldset key={id} className="w set-card" data-section={id} disabled={readOnly}>
              <h2>{title}</h2>
              <Component d={d} />
            </fieldset>
          ) : (
            <Component key={id} d={d} />
          ),
        )}
      </div>
    </>
  )
}
