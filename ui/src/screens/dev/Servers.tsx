import { useState } from 'react'
import { StatusGate } from '../../components/StatusGate'
import { fmtDuration } from '../../lib/format'
import { act, useCanAct, useSlice } from '../../store/store'
import { LogsModal } from './LogsModal'

// Servers list. Open and Stop always show; Logs and Restart show only when the row's can* flag allows them.
export default function Servers() {
  const slice = useSlice('servers')
  const canAct = useCanAct()
  const [logs, setLogs] = useState<{ title: string; lines: string[] } | null>(null)

  async function showLogs(label: string, key: string) {
    const res = await act('server.logs', { key })
    if (!res.ok) return
    const lines = (res.data as { lines?: string[] } | undefined)?.lines ?? []
    setLogs({ title: label, lines })
  }

  const denied = canAct ? undefined : 'View-only device'

  return (
    <div className="w">
      <div className="l">Servers</div>
      <StatusGate slice={slice}>
        {(d) => (
          <>
            {d.rows.map((r) => (
              <div className="li srv" key={r.key}>
                <div className="grow0">
                  <b>{r.label}</b>
                  <div className="m">{r.state === 'up' ? `up ${fmtDuration(r.upSec)}` : 'down'}</div>
                </div>
                <div className="srv-buttons">
                  <button type="button" className="t" disabled={!canAct || !r.canOpen} title={denied} onClick={() => void act('server.open', { key: r.key })}>
                    Open
                  </button>
                  <button type="button" className="t" disabled={!canAct || !r.canStop} title={denied} onClick={() => void act('server.stop', { key: r.key })}>
                    Stop
                  </button>
                  {r.canLogs && (
                    <button type="button" className="t" disabled={!canAct} title={denied} onClick={() => void showLogs(r.label, r.key)}>
                      Logs
                    </button>
                  )}
                  {r.canRestart && (
                    <button type="button" className="t" disabled={!canAct} title={denied} onClick={() => void act('server.restart', { key: r.key })}>
                      Restart
                    </button>
                  )}
                </div>
              </div>
            ))}
            {logs && <LogsModal title={logs.title} lines={logs.lines} onClose={() => setLogs(null)} />}
          </>
        )}
      </StatusGate>
    </div>
  )
}
