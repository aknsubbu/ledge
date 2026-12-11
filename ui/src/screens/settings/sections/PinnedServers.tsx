import { NumberField, TextField, type SectionProps, useSettingsReadOnly } from './shared'

export function PinnedServers({ d }: SectionProps) {
  const readOnly = useSettingsReadOnly()
  const rows = d.draft.pinnedServers
  return (
    <>
      {rows.map((s, i) => {
        const p = `/pinnedServers/${i}`
        const n = `Pinned server ${i + 1}`
        return (
          <div className="row" key={i}>
            <div className="r">
              <strong>{s.label || n}</strong>
              <button type="button" disabled={readOnly} aria-label={`Remove ${n}`} onClick={() => d.set(p, undefined)}>
                Remove
              </button>
            </div>
            <TextField d={d} path={`${p}/key`} label={`${n} key`} value={s.key} />
            <TextField d={d} path={`${p}/label`} label={`${n} label`} value={s.label} />
            <NumberField d={d} path={`${p}/port`} label={`${n} port`} value={s.port} />
            <TextField d={d} path={`${p}/cwd`} label={`${n} folder`} value={s.cwd} optional />
            <TextField d={d} path={`${p}/startCommand`} label={`${n} start command`} value={s.startCommand} optional />
            <TextField d={d} path={`${p}/logPath`} label={`${n} log file`} value={s.logPath} optional />
          </div>
        )
      })}
      <div className="r">
        <button
          type="button"
          disabled={readOnly}
          onClick={() => d.set(`/pinnedServers/${rows.length}`, { key: `server-${rows.length + 1}`, label: '', port: 3000 })}
        >
          Add server
        </button>
      </div>
    </>
  )
}
