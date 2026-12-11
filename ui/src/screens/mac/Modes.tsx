import { useState } from 'react'
import type { ModeApplyResult } from '../../contract'
import { StatusGate } from '../../components/StatusGate'
import { act, toast, useCanAct, useSlice } from '../../store/store'

// Mode presets (B7 publishes the slice). Applying a preset runs its actions; any failed action gets a summary toast.
export function Modes() {
  const slice = useSlice('modes')
  const canAct = useCanAct()
  const [failure, setFailure] = useState('')
  async function apply(id: string, name: string) {
    setFailure('')
    const response = await act('mode.apply', { id })
    if (!response.ok) return
    const results = (response.data as ModeApplyResult | undefined)?.results ?? []
    const failed = results.filter((item) => !item.ok)
    if (failed.length) {
      toast(`${failed.length} of ${results.length} actions failed`)
      const details = failed.map(({ action, error }) => error ? `${action} (${error.message})` : action)
      setFailure(`${name}: ${details.join(', ')} failed`)
    }
  }
  return (
    <StatusGate slice={slice}>
      {(d) => (
        <div className="seg">
          {d.presets.map((p) => (
            <button
              key={p.id}
              type="button"
              className={d.active === p.id ? 'mode on' : 'mode'}
              disabled={!canAct}
              title={canAct ? undefined : 'View-only device'}
              onClick={() => void apply(p.id, p.name)}
            >
              {p.name}
            </button>
          ))}
          {failure && <span role="status">{failure}</span>}
        </div>
      )}
    </StatusGate>
  )
}
