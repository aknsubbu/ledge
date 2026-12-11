import { useState } from 'react'
import { useConfirm } from '../../../components/ConfirmDialog'
import type { AgentKind, InstallPlan } from '../../../contract'
import { AGENT_NAMES } from '../../../lib/agents'
import { act, toast } from '../../../store/store'
import { agentParams, preview, type Connections } from './connections'
import { useSettingsReadOnly } from './shared'

const AGENT_NOTES: Partial<Record<AgentKind, string>> = {
  codex: 'Codex will ask you to trust the hook, and again whenever Ledge changes it.',
  antigravity:
    'While connected, Antigravity may ask in the terminal about commands it used to run on its own, even with Ledge closed.',
  grok: 'Tablet approval needs grok --always-approve. In that mode Ledge is the only thing asking.',
}

/** Per-agent connect, diff review, apply, and disconnect controls for Settings. */
export function AgentConnect({ agent, connections }: { agent: AgentKind; connections: Connections }) {
  const confirm = useConfirm()
  const readOnly = useSettingsReadOnly()
  const status = connections.status[agent]
  const [pending, setPending] = useState<InstallPlan>()
  const [busy, setBusy] = useState(false)
  const [reviewed, setReviewed] = useState(false)
  const [error, setError] = useState<string>()

  const name = AGENT_NAMES[agent]
  const label = agent === 'claude' ? 'Claude Code' : name
  const note = AGENT_NOTES[agent]
  const params = agentParams(agent)
  const connect = async () => {
    if (readOnly || busy) return
    setBusy(true)
    setError(undefined)
    const res = await preview(agent)
    setBusy(false)
    if (res.ok && res.data) {
      setReviewed(false)
      setPending(res.data as InstallPlan)
      return
    }
    const message = res.ok ? "Couldn't preview the changes" : res.error.message
    setError(message)
    toast(message)
  }

  const apply = async () => {
    if (!pending || !reviewed || readOnly || busy) return
    setBusy(true)
    setError(undefined)
    const res = await act('claude.install.apply', pending.previewId === undefined ? params : { ...params, previewId: pending.previewId })
    setBusy(false)
    if (!res.ok) {
      setError(res.error.message)
      return
    }
    toast(`Backup saved to ${(res.data as { backupPath: string }).backupPath}`)
    setPending(undefined)
    setReviewed(false)
    await connections.refresh(agent)
  }

  const disconnect = async () => {
    if (readOnly || busy) return
    const yes = await confirm({
      title: `Disconnect from ${label}?`,
      body:
        agent === 'claude'
          ? "Ledge's hooks and status line wrapper will be removed from your Claude settings."
          : `Ledge's hooks will be removed from your ${label} settings.`,
      confirmLabel: 'Disconnect',
    })
    if (!yes) return
    setBusy(true)
    setError(undefined)
    const res = await act('claude.install.uninstall', params)
    setBusy(false)
    if (!res.ok) {
      setError(res.error.message)
      return
    }
    toast(`Disconnected from ${label}`)
    await connections.refresh(agent)
  }

  const cancel = () => {
    setPending(undefined)
    setReviewed(false)
    setError(undefined)
  }

  return (
    <div className="row" data-agent={agent}>
      <div className="r">
        <div>
          <strong>{name}</strong>
          <div className="set-status" data-tone={error || status?.error ? 'attention' : status?.installed ? 'good' : 'quiet'}>
            {readOnly ? 'Managed on the Mac' : status?.installed === undefined ? (status ? 'Status unavailable' : 'Checking…') : status.installed ? 'Connected' : 'Not connected'}
          </div>
        </div>
        {!pending &&
          (status?.installed ? (
            <button type="button" disabled={readOnly || busy} onClick={() => void disconnect()}>
              Disconnect
            </button>
          ) : (
            <button type="button" disabled={readOnly || busy} onClick={() => void connect()}>
              {`Connect to ${label}`}
            </button>
          ))}
      </div>
      {note && <div className="m">{note}</div>}
      {(error || status?.error) && (
        <div role="alert" className="serr">
          {error || status?.error}
        </div>
      )}
      {pending && (
        <>
          <div className="m" style={{ overflowWrap: 'anywhere' }}>
            {pending.settingsPath}
          </div>
          <pre>{pending.diff}</pre>
          {pending.warnings.map((w) => (
            <div key={w} className="m">
              {w}
            </div>
          ))}
          <label>
            <input
              type="checkbox"
              checked={reviewed}
              disabled={readOnly || busy}
              onChange={(event) => setReviewed(event.target.checked)}
            />
            I reviewed the diff
          </label>
          <div className="r">
            <button type="button" disabled={readOnly || busy} onClick={cancel}>
              Cancel
            </button>
            <button type="button" className="on" disabled={readOnly || busy || !reviewed} onClick={() => void apply()}>
              Apply
            </button>
          </div>
        </>
      )}
    </div>
  )
}
