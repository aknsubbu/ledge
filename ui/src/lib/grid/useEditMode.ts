import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import type { ScreenName } from '../../screens'
import { act, toast, useCanAct } from '../../store/store'
import { useUi } from '../../store/ui'
import { debounce } from '../throttle'
import { dragRect, firstFreeSpot, hit, inside, moveOrSwap, resize, type Placed, type Rect } from './engine'

export type KnownWidget = { minSize: [number, number]; defaultRect: Rect; go?: ScreenName }
export type Ghost = { rect: Rect; ok: boolean }

const LONG_PRESS_MS = 550
const MOVE_TOLERANCE_PX = 8
const SAVE_DEBOUNCE_MS = 300

type Press = { timer: ReturnType<typeof setTimeout>; key?: string; x?: number; y?: number }
type Drag = {
  key: string
  mode: 'move' | 'resize'
  start: Rect
  x0: number
  y0: number
  cell: { cw: number; ch: number; k: number }
  next: Rect
  result: Placed | null // set when the current target is valid
}

// Home's edit mode: long-press to enter, drag/resize with a ghost, remove/add through a shelf.
// The hook owns the optimistic layout; `placed` (from the layout slice) is only adopted when its content
// changes and nothing is pending or in flight, so the echo of an earlier edit never clobbers a later one.
export function useEditMode(o: {
  placed: Placed
  known: Record<string, KnownWidget>
  cell: () => { cw: number; ch: number; k: number }
}) {
  const editing = useUi((s) => s.editing)
  const canAct = useCanAct()
  const [placed, setPlaced] = useState<Placed>(o.placed)
  const [ghost, setGhost] = useState<Ghost | null>(null)
  const [dragKey, setDragKey] = useState<string | null>(null)
  const [dragOffset, setDragOffset] = useState<{ dx: number; dy: number } | null>(null)

  const placedRef = useRef(o.placed)
  const latest = useRef({ known: o.known, cell: o.cell, canAct })
  latest.current = { known: o.known, cell: o.cell, canAct }
  const press = useRef<Press | null>(null)
  const drag = useRef<Drag | null>(null)
  const pending = useRef(false)
  const attached = useRef(false)

  const save = useMemo(
    () =>
      debounce((p: Placed) => {
        pending.current = false
        void act('layout.set', { version: 1, placed: p })
      }, SAVE_DEBOUNCE_MS),
    [],
  )

  const commit = useCallback(
    (next: Placed) => {
      placedRef.current = next
      setPlaced(next)
      pending.current = true
      save(next)
    },
    [save],
  )

  const sig = JSON.stringify(o.placed)
  useEffect(() => {
    if (pending.current || drag.current) return
    if (JSON.stringify(placedRef.current) !== sig) {
      placedRef.current = o.placed
      setPlaced(o.placed)
    }
  }, [sig]) // o.placed is covered by its content signature

  const cancelPress = useCallback(() => {
    if (press.current) clearTimeout(press.current.timer)
    press.current = null
  }, [])

  const endDrag = useCallback(
    (apply: boolean) => {
      const d = drag.current
      drag.current = null
      setDragKey(null)
      setGhost(null)
      setDragOffset(null)
      if (!d || !apply) return
      if (d.next.every((v, i) => v === d.start[i])) return
      if (d.result) commit(d.result)
      else toast('That space is taken')
    },
    [commit],
  )

  const listener = useCallback(
    (e: Event) => {
      const m = e as MouseEvent
      if (e.type === 'pointermove') {
        const d = drag.current
        if (d) {
          const dx = m.clientX - d.x0
          const dy = m.clientY - d.y0
          let next = dragRect(d.start, Math.round(dx / d.cell.cw), Math.round(dy / d.cell.ch), d.mode)
          let result: Placed | null
          if (d.mode === 'resize') {
            const min = latest.current.known[d.key]?.minSize ?? [1, 1]
            next = [next[0], next[1], Math.max(next[2], min[0]), Math.max(next[3], min[1])]
            const r = resize(placedRef.current, d.key, next, min)
            result = r.ok ? r.placed : null
          } else {
            const r = moveOrSwap(placedRef.current, d.key, next)
            result = r.ok ? r.placed : null
            setDragOffset({ dx: dx / d.cell.k, dy: dy / d.cell.k })
          }
          d.next = next
          d.result = result
          setGhost({ rect: next, ok: result !== null })
          return
        }
        const p = press.current
        if (p && p.x !== undefined && p.y !== undefined && Math.hypot(m.clientX - p.x, m.clientY - p.y) > MOVE_TOLERANCE_PX)
          cancelPress()
        return
      }
      if (e.type === 'pointerup') {
        const p = press.current
        cancelPress()
        const go = p?.key ? latest.current.known[p.key]?.go : undefined
        if (go) useUi.getState().go(go) // a tap: released before the long-press fired
        endDrag(true)
      } else {
        cancelPress()
        endDrag(false)
      }
      for (const t of ['pointermove', 'pointerup', 'pointercancel']) window.removeEventListener(t, listener)
      attached.current = false
    },
    [cancelPress, endDrag],
  )

  const attach = useCallback(() => {
    if (attached.current) return
    attached.current = true
    for (const t of ['pointermove', 'pointerup', 'pointercancel']) window.addEventListener(t, listener)
  }, [listener])

  useEffect(
    () => () => {
      cancelPress()
      for (const t of ['pointermove', 'pointerup', 'pointercancel']) window.removeEventListener(t, listener)
      attached.current = false
      save.flush() // navigating away within the debounce window must not lose the edit
    },
    [cancelPress, listener, save],
  )

  const startPress = useCallback(
    (key: string | undefined, e?: PointerEvent) => {
      cancelPress()
      press.current = {
        key,
        x: e?.clientX,
        y: e?.clientY,
        timer: setTimeout(() => {
          press.current = null
          if (latest.current.canAct) useUi.getState().setEditing(true)
        }, LONG_PRESS_MS),
      }
      attach()
    },
    [attach, cancelPress],
  )

  const pointerDown = useCallback(
    (key: string, e: PointerEvent, mode: 'move' | 'resize') => {
      if (!useUi.getState().editing) return startPress(key, e)
      const start = placedRef.current[key]
      if (!start) return
      drag.current = { key, mode, start, x0: e.clientX, y0: e.clientY, cell: latest.current.cell(), next: start, result: null }
      setDragKey(key)
      attach()
    },
    [attach, startPress],
  )

  const backgroundPointerDown = useCallback(
    (e?: PointerEvent) => {
      if (!useUi.getState().editing) startPress(undefined, e)
    },
    [startPress],
  )

  const remove = useCallback(
    (key: string) => {
      if (!(key in placedRef.current)) return
      const { [key]: _gone, ...rest } = placedRef.current
      commit(rest)
    },
    [commit],
  )

  const add = useCallback(
    (key: string) => {
      const cur = placedRef.current
      const kn = latest.current.known[key]
      if (!kn || key in cur) return
      const d = kn.defaultRect
      const defaultFree = inside(d) && !Object.values(cur).some((r) => hit(r, d))
      const rect = defaultFree ? d : (firstFreeSpot(cur, d[2], d[3]) ?? firstFreeSpot(cur, kn.minSize[0], kn.minSize[1]))
      if (!rect) return toast('No room. Remove or shrink a widget.')
      commit({ ...cur, [key]: [...rect] as Rect })
    },
    [commit],
  )

  const shelf = Object.keys(o.known).filter((k) => !(k in placed))

  return { editing, placed, ghost, dragKey, dragOffset, pointerDown, backgroundPointerDown, remove, add, shelf }
}
