import { useState } from 'react'
import { FoldRow, NumberField, TextField, type SectionProps, useSettingsReadOnly } from './shared'

// A React key per row for a list with no stable id of its own, so a row stays open or shut when one above goes.
function useRowKeys(length: number) {
  const [keys, setKeys] = useState(() => Array.from({ length }, (_, i) => i))
  if (keys.length < length) {
    const from = Math.max(-1, ...keys) + 1
    setKeys([...keys, ...Array.from({ length: length - keys.length }, (_, i) => from + i)])
  }
  return { keys, forget: (index: number) => setKeys(keys.filter((_, i) => i !== index)) }
}

export function PinnedServers({ d, fold }: SectionProps & { fold?: boolean }) {
  const readOnly = useSettingsReadOnly()
  const rows = d.draft.pinnedServers
  const { keys, forget } = useRowKeys(rows.length)
  return (
    <>
      {rows.map((s, i) => {
        const p = `/pinnedServers/${i}`
        const n = `Pinned server ${i + 1}`
        const shown = (short: string) => (fold ? short : undefined)
        const remove = (
          <button type="button" disabled={readOnly} aria-label={`Remove ${n}`}
            onClick={() => { forget(i); d.set(p, undefined) }}>
            Remove
          </button>
        )
        const fields = (
          <>
            <TextField d={d} path={`${p}/key`} label={`${n} key`} shown={shown('Key')} value={s.key} />
            <TextField d={d} path={`${p}/label`} label={`${n} label`} shown={shown('Label')} value={s.label} />
            <NumberField d={d} path={`${p}/port`} label={`${n} port`} shown={shown('Port')} value={s.port} />
            <TextField d={d} path={`${p}/cwd`} label={`${n} folder`} shown={shown('Folder')} value={s.cwd} optional />
            <TextField d={d} path={`${p}/startCommand`} label={`${n} start command`} shown={shown('Start command')}
              value={s.startCommand} optional />
            <TextField d={d} path={`${p}/logPath`} label={`${n} log file`} shown={shown('Log file')} value={s.logPath} optional />
          </>
        )
        return fold ? (
          <FoldRow key={keys[i]} title={s.label || n} isNew={!s.label}
            wrong={d.errors.some((e) => e.path.startsWith(`${p}/`))}>
            {fields}
            {remove}
          </FoldRow>
        ) : (
          <div className="row" key={keys[i]}>
            <div className="r">
              <strong>{s.label || n}</strong>
              {remove}
            </div>
            {fields}
          </div>
        )
      })}
      <div className="r">
        <button
          type="button"
          disabled={readOnly}
          onClick={() => d.set(`/pinnedServers/${rows.length}`, { key: `server-${Date.now().toString(36)}`, label: '', port: 3000 })}
        >
          Add server
        </button>
      </div>
    </>
  )
}
