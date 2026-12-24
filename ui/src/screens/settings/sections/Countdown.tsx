import { FieldError, type SectionProps } from './shared'

export function Countdown({ d }: SectionProps) {
  const countdown = d.draft.countdown
  const { label = '', date = '' } = countdown ?? {}
  function update(label: string, date: string) {
    d.set('/countdown', label || date ? { label, date } : undefined)
  }

  return (
    <>
      <p className="m">Show the days until an event in the Countdown widget on Home.</p>
      <label className="fld">
        <span>Countdown label</span>
        <input type="text" aria-label="Countdown label" placeholder="Launch" value={label}
          onChange={(e) => update(e.target.value, date)} />
        <FieldError d={d} path="/countdown/label" />
      </label>
      <label className="fld">
        <span>Countdown date</span>
        <input type="date" aria-label="Countdown date" value={date}
          onChange={(e) => update(label, e.target.value)} />
        <FieldError d={d} path="/countdown/date" />
      </label>
      <div className="r">
        <button type="button" disabled={!countdown} onClick={() => d.set('/countdown', undefined)}>
          Clear countdown
        </button>
      </div>
    </>
  )
}
