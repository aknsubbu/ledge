import { act, useCanAct, useSlice } from '../../store/store'
import { appLabel } from './logic'

// First eight pinned apps from settings.dock; click launches.
export function Dock() {
  const canAct = useCanAct()
  const settings = useSlice('settings')
  const ids = (settings.data?.dock ?? []).slice(0, 8)
  return (
    <div className="dock">
      {ids.map((id) => (
        <button
          key={id}
          type="button"
          className="t app"
          disabled={!canAct}
          title={canAct ? undefined : 'View-only device'}
          onClick={() => void act('app.launch', { bundleId: id })}
        >
          <img src={`/api/assets/icon/${id}`} alt="" />
          <span className="app-name">{appLabel(id)}</span>
        </button>
      ))}
    </div>
  )
}
