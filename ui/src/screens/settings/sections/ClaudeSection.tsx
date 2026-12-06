import { useCallback, useEffect, useState } from 'react'
import { useConfirm } from '../../../components/ConfirmDialog'
import type { InstallPlan } from '../../../contract'
import { act, toast } from '../../../store/store'
import { FirstRunGuide } from '../FirstRunGuide'
import { useSettingsReadOnly } from './shared'

// Read-only status check on mount; nothing is written until the user clicks Apply on a shown diff.
export function ClaudeSection() {
  const confirm = useConfirm()
  const readOnly = useSettingsReadOnly()
  const [status, setStatus] = useState<InstallPlan>()
  const [pending, setPending] = useState<InstallPlan>()
  const [busy, setBusy] = useState(false)
  const [reviewed, setReviewed] = useState(false)

  const preview = useCallback(async () => {
    const res = await act('claude.install.preview', {}, { silent: true })
    return res.ok ? (res.data as InstallPlan) : undefined
  }, [])

  useEffect(() => {
    if (readOnly) return
    let live = true
    void preview().then((p) => live && setStatus(p))
    return () => {
      live = false
    }
  }, [preview, readOnly])

  const connect = async () => {
    const plan = await preview()
    if (plan) {
      setReviewed(false)
      setPending(plan)
    }
    else toast("Couldn't preview the changes")
  }

  const apply = async () => {
    if (!pending || !reviewed || readOnly || busy) return
    setBusy(true)
    const res = await act('claude.install.apply', {})
    setBusy(false)
    if (!res.ok) return
    toast(`Backup saved to ${(res.data as { backupPath: string }).backupPath}`)
    setPending(undefined)
    setStatus(await preview())
  }

  const disconnect = async () => {
    const yes = await confirm({
      title: 'Disconnect from Claude Code?',
      body: "Ledge's hooks and status line wrapper will be removed from your Claude settings.",
      confirmLabel: 'Disconnect',
    })
    if (!yes) return
    const res = await act('claude.install.uninstall', {})
    if (res.ok) {
      toast('Disconnected from Claude Code')
      setStatus(await preview())
    }
  }

  return (
    <>
      {!readOnly && <FirstRunGuide />}
      <div className="m">{status ? (status.alreadyInstalled ? 'Connected' : 'Not connected') : '—'}</div>
      {pending ? (
        <>
          <pre>{pending.diff}</pre>
          {pending.warnings.map((w) => (
            <div key={w} className="m">
              {w}
            </div>
          ))}
          <label>
            <input type="checkbox" checked={reviewed} onChange={(event) => setReviewed(event.target.checked)} />
            I reviewed the diff
          </label>
          <div className="r">
            <button type="button" disabled={readOnly} onClick={() => setPending(undefined)}>
              Cancel
            </button>
            <button type="button" className="on" disabled={readOnly || busy || !reviewed} onClick={() => void apply()}>
              Apply
            </button>
          </div>
        </>
      ) : status?.alreadyInstalled ? (
        <div className="r">
          <button type="button" disabled={readOnly} onClick={() => void disconnect()}>
            Disconnect
          </button>
        </div>
      ) : (
        <div className="r">
          <button type="button" disabled={readOnly} onClick={() => void connect()}>
            Connect to Claude Code
          </button>
        </div>
      )}
    </>
  )
}
