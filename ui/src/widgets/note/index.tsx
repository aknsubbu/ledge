import { useEffect, useMemo, useRef, useState } from 'react'
import { StatusGate } from '../../components/StatusGate'
import { debounce } from '../../lib/throttle'
import { act, useCanAct, useSlice } from '../../store/store'
import type { Rect } from '../types'

export const defaultRect: Rect = [0, 0, 2, 1]
export const minSize: [number, number] = [2, 1]

export function Component() {
  const note = useSlice('note')
  return <StatusGate slice={note} label="Note">{(d) => <NoteEditor initial={d.text} />}</StatusGate>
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
