import { StatusGate } from '../../components/StatusGate'
import { act, toast, useCanAct, useSlice } from '../../store/store'

// Mode presets (B7 publishes the slice). Applying a preset runs its actions; any failed action gets a summary toast.
export function Modes() {
  const slice = useSlice('modes')
  const canAct = useCanAct()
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
              onClick={() => void apply(p.id)}
            >
              {p.name}
            </button>
          ))}
        </div>
      )}
    </StatusGate>
  )
}

async function apply(id: string): Promise<void> {
  const r = await act('mode.apply', { id })
  if (!r.ok) return
  const results = (r.data as { results?: { ok: boolean }[] } | undefined)?.results ?? []
  const failed = results.filter((x) => !x.ok).length
  if (failed > 0) toast(`${failed} of ${results.length} actions failed`)
}
