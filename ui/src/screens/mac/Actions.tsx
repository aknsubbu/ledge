import { useState } from 'react'
import { StatusGate } from '../../components/StatusGate'
import { act, toast, useCanAct, useSlice } from '../../store/store'
import { HoldButton } from './HoldButton'

// "Record" is hidden in v1 (no action or capability flag exists; index section 7 / contract gap 7).

// Screenshot, text from screen, clipboard history, lock, display off, hold to sleep.
export function Actions() {
  const canAct = useCanAct()
  const clip = useSlice('clipboard')
  const [clipOpen, setClipOpen] = useState(false)
  const deny = canAct ? undefined : 'View-only device'

  const run = (label: string, name: string) => (
    <button type="button" className="t" disabled={!canAct} title={deny} onClick={() => void act(name, {})}>
      {label}
    </button>
  )

  return (
    <div className="acts">
      <div className="g">
        {run('Screenshot', 'capture.screen')}
        {run('Text from screen', 'capture.ocr')}
        <span className="rel">
          <button type="button" className="t" disabled={!canAct} title={deny} onClick={() => setClipOpen((o) => !o)}>
            Clipboard
          </button>
          {clipOpen && (
            <div className="pop">
              <StatusGate slice={clip}>
                {(d) =>
                  d.items.map((i) => (
                    <button
                      key={i.id}
                      type="button"
                      className="t"
                      disabled={!canAct}
                      title={deny}
                      onClick={async () => {
                        const r = await act('clipboard.copy', { id: i.id })
                        if (r.ok) {
                          toast('Copied')
                          setClipOpen(false)
                        }
                      }}
                    >
                      {i.preview}
                    </button>
                  ))
                }
              </StatusGate>
            </div>
          )}
        </span>
      </div>
      <span style={{ flex: 1 }} />
      <div className="g">
        {run('Lock', 'power.lock')}
        {run('Display off', 'display.sleep')}
        <HoldButton disabled={!canAct} title={deny} onComplete={() => void act('power.sleep', {})}>
          Hold to sleep
        </HoldButton>
      </div>
    </div>
  )
}
