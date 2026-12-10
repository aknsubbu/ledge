import type { Session, UsageSlice } from '../../contract'
import { fmtClock, fmtResetsIn } from '../../lib/format'

export const NOT_REPORTED = 'Not reported by Claude Code on this plan/version'

type View = {
  pct: number | null
  resetsIn: string | null
  at: string | null
  weeklyPct: number | null
  hint: string | null
  asOf: string | null
}

export function limitView(usage: UsageSlice | undefined, now: number): View {
  const five = usage?.fiveHour
  const live = five !== undefined && now <= five.resetsAt
  const week = usage?.sevenDay
  return {
    pct: live ? five.usedPct : null,
    resetsIn: live ? fmtResetsIn(five.resetsAt, now) : null,
    at: live ? fmtClock(five.resetsAt) : null,
    weeklyPct: week && now <= week.resetsAt ? week.usedPct : null,
    hint: five === undefined ? NOT_REPORTED : null,
    asOf: usage?.asOf !== undefined && now - usage.asOf > 120 ? `as of ${fmtClock(usage.asOf)}` : null,
  }
}

// explicit, else first needsYou, else greatest lastEventAt
export function selectSession(sessions: Session[], explicitId?: string): Session | undefined {
  return (
    sessions.find((s) => s.id === explicitId) ??
    sessions.find((s) => s.status === 'needsYou') ??
    sessions.reduce<Session | undefined>((a, s) => (!a || s.lastEventAt > a.lastEventAt ? s : a), undefined)
  )
}

export const CHIP: Record<Session['status'], { text: string; bg: string | null }> = {
  needsYou: { text: 'Needs you', bg: '#c93400' },
  working: { text: 'Working', bg: '#0060df' },
  done: { text: 'Done', bg: '#1d7a35' },
  idle: { text: 'Idle', bg: null },
}

export const BUTTONS: Record<Session['status'], string[]> = {
  needsYou: ['Review request'],
  working: ['Diff', 'Interrupt'],
  done: ['Summary', 'Commit'],
  idle: [],
}

// "1 needs you · 2 working · 1 done"; statuses with no sessions are left out.
export function countSummary(sessions: Session[]): string {
  const count = (status: Session['status']) => sessions.filter((s) => s.status === status).length
  const waiting = count('needsYou')
  return [
    waiting > 0 && `${waiting} ${waiting === 1 ? 'needs' : 'need'} you`,
    count('working') > 0 && `${count('working')} working`,
    count('done') > 0 && `${count('done')} done`,
    count('idle') > 0 && `${count('idle')} idle`,
  ]
    .filter(Boolean)
    .join(' · ')
}
