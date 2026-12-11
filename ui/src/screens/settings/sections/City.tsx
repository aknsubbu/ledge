import { useState } from 'react'
import { CITIES, DEFAULT_CITY, findCity } from './cities'
import { FieldError, NumberField, TextField, type SectionProps, useSettingsReadOnly } from './shared'

const OTHER = 'other'
const SAVED = 'saved'

export function City({ d }: SectionProps) {
  const readOnly = useSettingsReadOnly()
  const city = d.draft.city
  const listed = findCity(city ?? DEFAULT_CITY)
  const matchesPreset = listed !== undefined && city !== undefined && listed.lat === city.lat && listed.lon === city.lon
  const [other, setOther] = useState(() => d.errors.some((e) => e.path.startsWith('/city')) || (d.isEdited('city') && !matchesPreset))

  const pick = (value: string) => {
    setOther(value === OTHER)
    const next = CITIES.find((c) => c.label === value)
    if (next) d.set('/city', { ...next })
  }

  return (
    <>
      <div className="fld">
        <label htmlFor="settings-city">Weather city</label>
        <select id="settings-city" aria-label="Weather city" disabled={readOnly} value={other ? OTHER : (listed?.label ?? SAVED)} onChange={(e) => pick(e.target.value)}>
          {!listed && <option value={SAVED}>{city?.label || 'Custom city'}</option>}
          {CITIES.map((c) => (
            <option key={c.label} value={c.label}>
              {c.label}
            </option>
          ))}
          <option value={OTHER}>Other city…</option>
        </select>
        {!other && <FieldError d={d} path="/city" />}
      </div>
      {other && (
        <>
          <TextField d={d} path="/city/label" label="City label" value={city?.label} />
          <div className="r">
            <NumberField d={d} path="/city/lat" label="Latitude" value={city?.lat} />
            <NumberField d={d} path="/city/lon" label="Longitude" value={city?.lon} />
          </div>
        </>
      )}
      <div className="set-control-row">
        <div className="set-row-label">Temperature units</div>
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
      </div>
    </>
  )
}
