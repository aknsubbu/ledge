import { memo } from 'react'
import type { ApprovalChange } from '../../contract'
import { diffRows } from './diff'

type Props = { change: ApprovalChange; number: number; total: number; write: boolean }

export const ApprovalDiff = memo(function ApprovalDiff({ change, number, total, write }: Props) {
  const rows = diffRows(change.before, change.after, write)
  return (
    <section className="ap-diff">
      <header>
        {total > 1 && <b>Change {number} of {total}</b>}
        {change.everyMatch && <strong>Replaces every match</strong>}
        {rows.length > 12 && <span>{rows.length} lines — scroll to see all</span>}
      </header>
      <div className="ap-diff-head">
        {!write && <b>Before</b>}
        <b>{write ? 'Will be written' : 'After'}</b>
      </div>
      <div className="ap-diff-body">
        {rows.map((row, index) => (
          <div className="ap-diff-row" key={index}>
            {row.map((cell, side) => (
              <div key={side} data-kind={cell.kind}>{cell.text}</div>
            ))}
          </div>
        ))}
      </div>
    </section>
  )
})
