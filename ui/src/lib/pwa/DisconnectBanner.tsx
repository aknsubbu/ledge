import type { ConnState } from './connection'
import './pwa.css'

export function DisconnectBanner({ state, onRetry }: { state: ConnState; onRetry: () => void }) {
  if (!state.showBanner) return null
  return (
    <aside className="pwa-disconnect">
      <div role="status">Disconnected from Mac — retrying</div>
      {state.retryInMs !== undefined && <span>Retrying in {Math.ceil(state.retryInMs / 1000)}s</span>}
      <button type="button" onClick={onRetry}>Retry now</button>
    </aside>
  )
}
