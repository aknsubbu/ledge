import { useState } from 'react'
import { CITIES, DEFAULT_CITY, findCity } from './cities'
import { FieldError, NumberField, TextField, type SectionProps, useSettingsReadOnly } from './shared'

const OTHER = 'other'
const SAVED = 'saved'

export function City({ d }: SectionProps) {
  const readOnly = useSettingsReadOnly()
  const city = d.draft.city
  const listed = findCity(city ?? DEFAULT_CITY)
  const [other, setOther] = useState(() => {
    const matchesPreset = city && listed && listed.lat === city.lat && listed.lon === city.lon
    return d.errors.some((e) => e.path.startsWith('/city')) || (d.changed.includes('city') && !matchesPreset)
  })

  const pick = (value: string) => {
    setOther(value === OTHER)
    const next = CITIES.find((c) => c.label === value)
    if (next) d.set('/city', { ...next })
  }

  return (
    <>
      <label className="fld">
        <span>Weather city</span>
        <select aria-label="Weather city" disabled={readOnly} value={other ? OTHER : (listed?.label ?? SAVED)} onChange={(e) => pick(e.target.value)}>
          {!listed && <option value={SAVED}>{city?.label || 'Custom city'}</option>}
          {CITIES.map((c) => (
            <option key={c.label} value={c.label}>
              {c.label}
            </option>
          ))}
          <option value={OTHER}>Other city…</option>
        </select>
        {!other && <FieldError d={d} path="/city" />}
      </label>
      {other && (
        <>
          <TextField d={d} path="/city/label" label="City label" value={city?.label} />
          <div className="coordinates">
            <NumberField d={d} path="/city/lat" label="Latitude" value={city?.lat} />
            <NumberField d={d} path="/city/lon" label="Longitude" value={city?.lon} />
          </div>
        </>
      )}
      <div className="setting-line"><span>Temperature units</span>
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
      </div></div>
    </>
  )
}
