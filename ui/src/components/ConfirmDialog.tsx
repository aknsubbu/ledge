import { create } from 'zustand'

type Request = { title: string; body?: string; confirmLabel: string; resolve: (v: boolean) => void }
const useConfirmStore = create<{ req?: Request }>()(() => ({}))

// Returns a promise that resolves when the user answers the dialog hosted by <ConfirmDialog/>.
export function useConfirm(): (o: { title: string; body?: string; confirmLabel: string }) => Promise<boolean> {
  return (o) => new Promise<boolean>((resolve) => useConfirmStore.setState({ req: { ...o, resolve } }))
}

export function ConfirmDialog() {
  const req = useConfirmStore((s) => s.req)
  if (!req) return null
  const done = (v: boolean) => {
    useConfirmStore.setState({ req: undefined })
    req.resolve(v)
  }
  return (
    <div id="ap" data-confirm="" style={{ display: 'grid' }}>
      <div className="w">
        <div className="l">{req.title}</div>
        {req.body && <div className="m">{req.body}</div>}
        <div className="g">
          <button type="button" className="t" onClick={() => done(false)}>
            Cancel
          </button>
          <button type="button" className="t on" onClick={() => done(true)}>
            {req.confirmLabel}
          </button>
        </div>
      </div>
    </div>
  )
}
