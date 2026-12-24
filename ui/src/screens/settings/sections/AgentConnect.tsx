import { useCallback, useEffect, useMemo, useState } from 'react'
import { AgentIcon } from '../../../components/AgentIcon'
import { useConfirm } from '../../../components/ConfirmDialog'
import type { AgentKind, InstallPlan } from '../../../contract'
import { AGENT_NAMES } from '../../../lib/agents'
import { act, toast, useSlice } from '../../../store/store'
import type { ActionResult } from '../../../store/types'
import { useSettingsReadOnly } from './shared'

const AGENT_NOTES: Partial<Record<AgentKind, string>> = {
  codex: 'For live sessions and approvals, review and trust new or changed Ledge hooks in Codex with /hooks. Start a new session to see activity.',
  antigravity:
    'While connected, Antigravity may ask in the terminal about commands it used to run on its own, even with Ledge closed.',
  grok: 'Tablet approval needs grok --always-approve. In that mode Ledge is the only thing asking.',
}

/** Per-agent connect, diff review, apply, and disconnect controls for Settings. */
export function AgentConnect({ agent }: { agent: AgentKind }) {
  const confirm = useConfirm()
  const readOnly = useSettingsReadOnly()
  const sharedStatus = useSlice('appinfo').data?.agentConnections?.[agent]
  const [localStatus, setLocalStatus] = useState<boolean>()
  const connected = readOnly ? sharedStatus : localStatus
  const [pending, setPending] = useState<InstallPlan>()
  const [busy, setBusy] = useState(false)
  const [reviewed, setReviewed] = useState(false)
  const [error, setError] = useState<string>()

  const name = AGENT_NAMES[agent]
  const label = agent === 'claude' ? 'Claude Code' : name
  const note = AGENT_NOTES[agent]
  // Claude keeps an empty params object so existing hook installs stay compatible.
  const params = useMemo(() => (agent === 'claude' ? {} : { agent }), [agent])

  const fetchPreview = useCallback(() => act('claude.install.preview', params, { silent: true }), [params])

  const applyStatusResult = useCallback((res: ActionResult) => {
    if (res.ok && res.data) {
      setError(undefined)
      setLocalStatus((res.data as InstallPlan).alreadyInstalled)
    } else {
      setError(res.ok ? "Couldn't check the connection" : res.error.message)
    }
  }, [])

  // Read-only status check on mount; nothing is written until the user clicks Apply on a shown diff.
  useEffect(() => {
    if (readOnly) return
    let live = true
    void fetchPreview().then((res) => {
      if (live) applyStatusResult(res)
    })
    return () => {
      live = false
    }
  }, [applyStatusResult, fetchPreview, readOnly])

  const retry = async () => {
    if (readOnly || busy) return
    setBusy(true)
    applyStatusResult(await fetchPreview())
    setBusy(false)
  }

  const connect = async () => {
    if (readOnly || busy) return
    setBusy(true)
    setError(undefined)
    const res = await fetchPreview()
    setBusy(false)
    if (res.ok && res.data) {
      applyStatusResult(res)
      if ((res.data as InstallPlan).alreadyInstalled) return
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
    setLocalStatus(true)
    setPending(undefined)
    setReviewed(false)
    applyStatusResult(await fetchPreview())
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
    setLocalStatus(false)
    applyStatusResult(await fetchPreview())
  }

  const cancel = () => {
    setPending(undefined)
    setReviewed(false)
    setError(undefined)
  }

  const statusText = connected !== undefined ? (connected ? 'Connected' : 'Not connected')
    : readOnly ? 'Check on Mac' : error ? 'Status unavailable' : 'Checking connection…'

  return (
    <div className="row" data-agent={agent}>
      <div className="r agent-header">
        <div className="agent-identity">
          <AgentIcon agent={agent} size={22} />
          <strong>{name}</strong>
          <div className={connected ? 'agent-status connected' : error ? 'agent-status error' : 'agent-status'}>
            {statusText}
          </div>
        </div>
        {!pending &&
          (error && connected === undefined && !readOnly ? (
            <button type="button" disabled={busy} onClick={() => void retry()}>Retry</button>
          ) : connected ? (
            <button type="button" disabled={readOnly || busy} onClick={() => void disconnect()}>
              Disconnect
            </button>
          ) : (
            <button type="button" aria-label={`Connect to ${label}`} disabled={readOnly || busy || connected === undefined} onClick={() => void connect()}>
              Connect
            </button>
          ))}
      </div>
      {note && <div className="m">{note}</div>}
      {error && (
        <div role="alert" className="serr">
          {error}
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
