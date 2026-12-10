import { useEffect, useMemo, useRef, useState } from 'react'
import { StatusGate } from '../../components/StatusGate'
import { debounce } from '../../lib/throttle'
import { act, useCanAct, useSlice } from '../../store/store'
import { sizeOf } from '../shared/size'
import type { Rect, WidgetProps } from '../types'
import './note.css'

export const defaultRect: Rect = [0, 0, 2, 1]
export const minSize: [number, number] = [2, 1]

export function Component({ rect = defaultRect }: Partial<WidgetProps>) {
  const note = useSlice('note')
  return (
    <StatusGate slice={note} label="Note" variant="widget">
      {(d) => (
        <div className="wg wg-note" data-size={sizeOf(rect)}>
          <div className="nt-head">Note</div>
          <NoteEditor initial={d.text} />
        </div>
      )}
    </StatusGate>
  )
}

function NoteEditor({ initial }: { initial: string }) {
  const canAct = useCanAct()
  const [text, setText] = useState(initial)
  const focused = useRef(false)
  const save = useMemo(() => debounce((t: string) => void act('note.set', { text: t }), 500), [])
  // Echoes of the slice never overwrite text the user is typing.
  useEffect(() => {
    if (!focused.current) setText(initial)
  }, [initial])
  useEffect(() => () => save.flush(), [save])
  return (
    <textarea
      aria-label="Note"
      value={text}
      readOnly={!canAct}
      onFocus={() => {
        focused.current = true
      }}
      onBlur={() => {
        focused.current = false
        save.flush()
      }}
      onChange={(e) => {
        setText(e.target.value)
        save(e.target.value)
      }}
    />
  )
}
