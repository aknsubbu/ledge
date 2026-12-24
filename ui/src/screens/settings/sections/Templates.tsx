import { FoldRow, TextField, type SectionProps, useSettingsReadOnly } from './shared'

export function Templates({ d, fold }: SectionProps & { fold?: boolean }) {
  const readOnly = useSettingsReadOnly()
  const rows = d.draft.promptTemplates
  return (
    <>
      {rows.map((t, i) => {
        const p = `/promptTemplates/${i}`
        const n = `Template ${i + 1}`
        const remove = (
          <button type="button" disabled={readOnly} aria-label={`Remove ${n}`} onClick={() => d.set(p, undefined)}>
            Remove
          </button>
        )
        const fields = (
          <>
            <TextField d={d} path={`${p}/label`} label={`${n} label`} shown={fold ? 'Label' : undefined} value={t.label} />
            <TextField d={d} path={`${p}/text`} label={`${n} text`} shown={fold ? 'Text' : undefined} value={t.text} />
          </>
        )
        return fold ? (
          <FoldRow key={t.id} title={t.label || n} isNew={!t.label}
            wrong={d.errors.some((e) => e.path.startsWith(`${p}/`))}>
            {fields}
            {remove}
          </FoldRow>
        ) : (
          <div className="row" key={t.id}>
            <div className="r">
              <strong>{t.label || n}</strong>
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
          onClick={() => d.set(`/promptTemplates/${rows.length}`, { id: `tpl-${Date.now().toString(36)}`, label: '', text: '' })}
        >
          Add template
        </button>
      </div>
    </>
  )
}
