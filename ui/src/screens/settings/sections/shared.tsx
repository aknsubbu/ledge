import { useEffect, useRef, useState, type ReactNode } from 'react'
import { useClient, useSlice } from '../../../store/store'
import type { SettingsDraft } from '../draft'

export type SectionProps = { d: SettingsDraft }

export function useSettingsReadOnly() {
  const client = useClient()
  const lan = useSlice('lan').data
  return client.kind === 'lan' || (lan !== undefined && lan.port === undefined)
}

// Inline alert for every validation error at `path` or below it.
export function FieldError({ d, path, exact = false }: { d: SettingsDraft; path: string; exact?: boolean }) {
  const hits = d.errors.filter((e) => e.path === path || (!exact && e.path.startsWith(`${path}/`)))
  return (
    <>
      {hits.map((e) => (
        <div key={e.path + e.message} role="alert" className="serr">
          {e.message}
        </div>
      ))}
    </>
  )
}

// Text input that removes its key when emptied (optional settings keys).
export function TextField({
  d,
  path,
  label,
  shown,
  value,
  optional = false,
}: {
  d: SettingsDraft
  path: string
  label: string
  /** A shorter visible label; `label` stays the accessible name. */
  shown?: string
  value: string | undefined
  optional?: boolean
}) {
  const readOnly = useSettingsReadOnly()
  return (
    <label className="fld">
      <span>{shown ?? label}</span>
      <input
        type="text"
        aria-label={label}
        disabled={readOnly}
        value={value ?? ''}
        onChange={(e) => d.set(path, optional && e.target.value === '' ? undefined : e.target.value)}
      />
      <FieldError d={d} path={path} />
    </label>
  )
}

// Number input; an empty box removes the key so validation reports it as missing.
export function NumberField({
  d,
  path,
  label,
  shown,
  value,
}: {
  d: SettingsDraft
  path: string
  label: string
  shown?: string
  value: number | undefined
}) {
  const readOnly = useSettingsReadOnly()
  return (
    <label className="fld">
      <span>{shown ?? label}</span>
      <input
        type="number"
        aria-label={label}
        disabled={readOnly}
        value={value ?? ''}
        onChange={(e) => d.set(path, e.target.value === '' ? undefined : Number(e.target.value))}
      />
      <FieldError d={d} path={path} />
    </label>
  )
}

// Editable list of strings with add/remove, used by scan roots and dock apps.
export function StringList({
  d,
  path,
  items,
  label,
  max,
  placeholder,
}: {
  d: SettingsDraft
  path: string
  items: string[]
  label: string
  max?: number
  placeholder: string
}) {
  const readOnly = useSettingsReadOnly()
  const full = max !== undefined && items.length >= max
  return (
    <>
      {items.map((v, i) => (
        <div className="r" key={i}>
          <TextField d={d} path={`${path}/${i}`} label={`${label} ${i + 1}`} value={v} />
          <button type="button" disabled={readOnly} aria-label={`Remove ${label} ${i + 1}`} onClick={() => d.set(`${path}/${i}`, undefined)}>
            Remove
          </button>
        </div>
      ))}
      <FieldError d={d} path={path} exact />
      <div className="r">
        <button type="button" disabled={readOnly || full} onClick={() => d.set(`${path}/${items.length}`, '')}>
          {`Add ${placeholder}`}
        </button>
        {full && <span className="m">{`Maximum ${max}`}</span>}
      </div>
    </>
  )
}

// One line that opens to edit, for the Mac window. A row that starts without a name, or has an error, is open.
export function FoldRow({ title, isNew, wrong, children }: {
  title: string
  isNew: boolean
  wrong: boolean
  children: ReactNode
}) {
  const [startOpen] = useState(isNew)
  const row = useRef<HTMLDetailsElement>(null)
  useEffect(() => { if (wrong) row.current!.open = true }, [wrong])
  return (
    <details className="fold" ref={row} open={startOpen}>
      <summary>{title}</summary>
      {children}
    </details>
  )
}
