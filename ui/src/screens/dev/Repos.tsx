import { useConfirm } from '../../components/ConfirmDialog'
import { StatusGate } from '../../components/StatusGate'
import { act, useCanAct, useSlice } from '../../store/store'
import type { SliceData } from '../../store/types'

type Repo = SliceData<'repos'>['rows'][number]

// "6 uncommitted · 2 unpushed · main"; "clean · main" when nothing is pending.
function subtitle(r: Repo): string {
  const parts: string[] = []
  if (r.uncommitted > 0) parts.push(`${r.uncommitted} uncommitted`)
  if (r.ahead > 0) parts.push(`${r.ahead} unpushed`)
  if (parts.length === 0) parts.push('clean')
  if (r.branch) parts.push(r.branch)
  return parts.join(' · ')
}

export default function Repos() {
  const slice = useSlice('repos')
  const canAct = useCanAct()
  const confirm = useConfirm()

  async function push(r: Repo) {
    const commits = r.ahead === 1 ? '1 commit' : `${r.ahead} commits`
    const ok = await confirm({
      title: `Push ${r.branch ?? 'this repo'} (${commits} ahead)?`,
      body: r.path,
      confirmLabel: 'Push',
    })
    if (ok) await act('repo.push', { path: r.path })
  }

  return (
    <div className="w">
      <div className="l">Repos at risk</div>
      <StatusGate slice={slice}>
        {(d) => (
          <>
            {d.rows.map((r) => (
              <div className="li" key={r.path}>
                <div className="grow0">
                  <b>{r.name}</b>
                  <div className="m">{subtitle(r)}</div>
                </div>
                <button type="button" className="t" disabled={!canAct} title={canAct ? undefined : 'View-only device'} onClick={() => void act('repo.open', { path: r.path })}>
                  Open
                </button>
                {r.ahead > 0 && (
                  <button type="button" className="t" disabled={!canAct} title={canAct ? undefined : 'View-only device'} onClick={() => void push(r)}>
                    Push
                  </button>
                )}
              </div>
            ))}
          </>
        )}
      </StatusGate>
    </div>
  )
}
