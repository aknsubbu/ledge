import { NumberField, TextField, type SectionProps, useSettingsReadOnly } from './shared'

export function City({ d }: SectionProps) {
  const readOnly = useSettingsReadOnly()
  const city = d.draft.city
  return (
    <>
      <TextField d={d} path="/city/label" label="City label" value={city?.label} />
      <div className="r">
        <NumberField d={d} path="/city/lat" label="Latitude" value={city?.lat} />
        <NumberField d={d} path="/city/lon" label="Longitude" value={city?.lon} />
      </div>
      <div className="seg" role="group" aria-label="Units">
        {(['C', 'F'] as const).map((u) => (
          <button
            key={u}
            type="button"
            disabled={readOnly}
            className={d.draft.units === u ? 'on' : undefined}
            aria-pressed={d.draft.units === u}
            onClick={() => d.set('/units', u)}
          >
            {`°${u}`}
          </button>
        ))}
      </div>
      {city && (
        <div className="r">
          <button type="button" disabled={readOnly} onClick={() => d.set('/city', undefined)}>
            Clear city
          </button>
        </div>
      )}
    </>
  )
}
