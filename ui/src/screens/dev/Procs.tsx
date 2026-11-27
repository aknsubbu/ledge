import { useState } from 'react'
import { useConfirm } from '../../components/ConfirmDialog'
import { StatusGate } from '../../components/StatusGate'
import { fmtBytes, fmtPct } from '../../lib/format'
import { act, useCanAct, useSlice } from '../../store/store'
import type { SliceData } from '../../store/types'
import { quitLabel } from './logic'

type Row = SliceData<'procs'>['rows'][number]

// Top processes. First press asks, then the button reads "Force" 3 s later (quitLabel) and sends force:true.
export default function Procs() {
  const slice = useSlice('procs')
  const canAct = useCanAct()
  const confirm = useConfirm()
  const [clicked, setClicked] = useState<Record<number, number>>({})
  const [, setTick] = useState(0)

  async function quit(p: Row) {
    const force = quitLabel(clicked[p.pid] ?? null, Date.now()) === 'Force'
    const ok = await confirm(
      force
        ? { title: `Force quit ${p.name}?`, body: 'Unsaved work in it will be lost.', confirmLabel: 'Force' }
        : { title: `Quit ${p.name}?`, body: 'Unsaved work in it may be lost.', confirmLabel: 'Quit' },
    )
    if (!ok) return
    if (!force) {
      setClicked((c) => ({ ...c, [p.pid]: Date.now() }))
      setTimeout(() => setTick((t) => t + 1), 3000)
    }
    await act('proc.terminate', { pid: p.pid, startedAt: p.startedAt, force })
  }

  return (
    <div className="w">
      <div className="l">Top processes</div>
      <StatusGate slice={slice}>
        {(d) => (
          <>
            {d.rows.map((p) => {
              const label = quitLabel(clicked[p.pid] ?? null, Date.now())
              return (
                <div className="li" key={p.pid}>
                  <div className="grow0">
                    <b>{p.name}</b>
                    <div className="m">
                      {fmtPct(p.cpuPct)} CPU · {fmtBytes(p.rssBytes)}
                    </div>
                  </div>
                  <button
                    type="button"
                    className="t"
                    disabled={!p.killable || !canAct}
                    title={canAct ? undefined : 'View-only device'}
                    onClick={() => void quit(p)}
                  >
                    {label}
                  </button>
                </div>
              )
            })}
          </>
        )}
      </StatusGate>
    </div>
  )
}
