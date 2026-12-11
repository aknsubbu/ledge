import { TextField, type SectionProps, useSettingsReadOnly } from './shared'

export function Templates({ d }: SectionProps) {
  const readOnly = useSettingsReadOnly()
  const rows = d.draft.promptTemplates
  return (
    <>
      {rows.map((t, i) => {
        const p = `/promptTemplates/${i}`
        const n = `Template ${i + 1}`
        return (
          <div className="row" key={t.id}>
            <div className="r">
              <strong>{t.label || n}</strong>
              <button type="button" disabled={readOnly} aria-label={`Remove ${n}`} onClick={() => d.set(p, undefined)}>
                Remove
              </button>
            </div>
            <TextField d={d} path={`${p}/label`} label={`${n} label`} value={t.label} />
            <TextField d={d} path={`${p}/text`} label={`${n} text`} value={t.text} />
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
