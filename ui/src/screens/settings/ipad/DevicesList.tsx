import { useEffect, useRef, useState } from 'react'
import type { FormEvent } from 'react'
import { useConfirm } from '../../../components/ConfirmDialog'
import type { LanDevice } from '../../../contract'
import { fmtClock } from '../../../lib/format'
import { act, toast } from '../../../store/store'

export function DevicesList({ devices }: { devices?: LanDevice[] }) {
  const previousIds = useRef<Set<string> | undefined>(undefined)
  useEffect(() => {
    const nextIds = new Set(devices?.map(({ id }) => id))
    const previous = previousIds.current
    previousIds.current = nextIds
    const paired = previous && devices?.filter(({ id }) => !previous.has(id))
    if (paired && nextIds.size > previous.size && paired.length > 0) {
      toast(`Paired ${paired.map(({ name }) => name).join(', ')}`)
    }
  }, [devices])

  return (
    <div className="ipad-devices">
      <h3>Paired devices</h3>
      {devices?.length ? (
        <ul>
          {devices.map((device) => <DeviceRow key={device.id} device={device} />)}
        </ul>
      ) : <p className="m">No paired devices</p>}
    </div>
  )
}

function DeviceRow({ device }: { device: LanDevice }) {
  const { id, name, scope, lastSeenAt } = device
  const confirm = useConfirm()
  const [draft, setDraft] = useState<string>()
  const [busy, setBusy] = useState(false)

  async function rename(event: FormEvent<HTMLFormElement>) {
    event.preventDefault()
    if (!draft?.trim()) return
    setBusy(true)
    const result = await act('lan.device.rename', { id, name: draft.trim() })
    setBusy(false)
    if (result.ok) setDraft(undefined)
  }

  async function revoke() {
    setBusy(true)
    try {
      const yes = await confirm({ title: `Revoke ${name}?`, confirmLabel: 'Revoke' })
      if (yes) await act('lan.device.revoke', { id })
    } finally {
      setBusy(false)
    }
  }

  return (
    <li className="row">
      <div className="ipad-device-name">
        <strong>{name}</strong>
        <span className="ipad-scope">{scope === 'control' ? 'Control' : 'View'}</span>
      </div>
      <span className="m">{lastSeenAt === undefined ? '—' : `Last seen ${fmtClock(lastSeenAt)}`}</span>
      {draft === undefined ? (
        <div className="ipad-actions">
          <button type="button" disabled={busy} onClick={() => setDraft(name)}>Rename</button>
          <button type="button" disabled={busy} onClick={() => void revoke()}>Revoke</button>
        </div>
      ) : (
        <form className="ipad-actions" onSubmit={(event) => void rename(event)}>
          <input
            type="text"
            aria-label="New device name"
            value={draft}
            onChange={(event) => setDraft(event.target.value)}
            disabled={busy}
          />
          <button type="submit" disabled={busy || !draft.trim()}>Save name</button>
          <button type="button" disabled={busy} onClick={() => setDraft(undefined)}>Cancel</button>
        </form>
      )}
    </li>
  )
}
