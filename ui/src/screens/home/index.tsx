import { useCallback, useEffect, useMemo, useRef, useState } from 'react'
import { validateLayout } from '../../lib/grid/engine'
import { useEditMode } from '../../lib/grid/useEditMode'
import { useCanAct, useSlice } from '../../store/store'
import { useUi } from '../../store/ui'
import { widgets } from '../../widgets/registry'
import type { WidgetModule } from '../../widgets/types'
import { Frame, gridArea } from './Frame'
import { Gallery } from './Gallery'
import './home.css'

const KEYS = Object.keys(widgets)
const NAMES = Object.fromEntries(KEYS.map((k) => [k, widgets[k as keyof typeof widgets].name]))
const COLS = 6
const ROWS = 4
const GAP = 14

export default function Home() {
  const layout = useSlice('layout')
  const canAct = useCanAct()
  const homeRef = useRef<HTMLElement>(null)
  const [mods, setMods] = useState<Record<string, WidgetModule>>({})
  const [galOpen, setGalOpen] = useState(false)

  useEffect(() => {
    let live = true
    for (const k of KEYS)
      void widgets[k as keyof typeof widgets].load().then((m) => {
        if (live) setMods((p) => ({ ...p, [k]: m }))
      })
    return () => {
      live = false
    }
  }, [])

  const known = useMemo(
    () =>
      Object.fromEntries(
        KEYS.map((k) => [k, { minSize: mods[k]?.minSize ?? [1, 1], defaultRect: mods[k]?.defaultRect ?? [0, 0, 1, 1], go: mods[k]?.go }]),
      ),
    [mods],
  ) as Parameters<typeof useEditMode>[0]['known']
  const fromSlice = useMemo(() => validateLayout(layout.data, KEYS), [layout.data])

  // Wireframe cell(): the grid's on-screen cell pitch and the stage scale factor.
  const cell = useCallback(() => {
    const el = homeRef.current!
    const r = el.getBoundingClientRect()
    const k = r.width / el.offsetWidth
    const g = GAP * k
    return { cw: (r.width + g) / COLS, ch: (r.height + g) / ROWS, k }
  }, [])

  const edit = useEditMode({ placed: fromSlice, known, cell })

  useEffect(() => {
    if (!edit.editing) setGalOpen(false)
  }, [edit.editing])

  useEffect(() => {
    const pad = document.getElementById('pad')
    pad?.classList.toggle('editing', edit.editing)
    return () => pad?.classList.remove('editing')
  }, [edit.editing])

  return (
    <>
      <div id="etools">
        <button
          id="addw"
          aria-label="Add widget"
          disabled={!canAct}
          title={canAct ? undefined : 'View-only device'}
          onClick={() => setGalOpen((o) => !o)}
        >
          ＋
        </button>
        <button
          id="editw"
          aria-label="Edit Home"
          disabled={!canAct}
          title={canAct ? undefined : 'View-only device'}
          onClick={() => useUi.getState().setEditing(!edit.editing)}
        >
          {edit.editing ? '✓' : '✎'}
        </button>
      </div>
      <section id="home" className="on" ref={homeRef} onPointerDown={(e) => edit.backgroundPointerDown(e.nativeEvent)}>
        {Object.entries(edit.placed).map(([k, rect]) => (
          <Frame
            key={k}
            k={k}
            name={NAMES[k] ?? k}
            rect={rect}
            mod={mods[k]}
            editing={edit.editing}
            dragging={edit.dragKey === k}
            offset={edit.dragOffset}
            onPointerDown={edit.pointerDown}
            onRemove={edit.remove}
          />
        ))}
        {edit.ghost && (
          <div id="ghost" className={edit.ghost.ok ? undefined : 'bad'} style={{ display: 'block', gridArea: gridArea(edit.ghost.rect) }} />
        )}
      </section>
      <Gallery
        open={galOpen}
        shelf={edit.shelf}
        names={NAMES}
        mods={mods}
        onPick={(k) => {
          edit.add(k)
          setGalOpen(false)
        }}
      />
    </>
  )
}
