const DASH = '—'

const isNum = (n: number | null | undefined): n is number => typeof n === 'number' && Number.isFinite(n)
const pad = (n: number) => String(n).padStart(2, '0')

export function fmtBytes(n?: number | null): string {
  if (!isNum(n)) return DASH
  const units = ['B', 'KB', 'MB', 'GB', 'TB']
  let v = n
  let i = 0
  while (v >= 1024 && i < units.length - 1) {
    v /= 1024
    i++
  }
  if (i >= 3) return `${Number(v.toFixed(1))} ${units[i]}`
  return `${Math.round(v)} ${units[i]}`
}

export function fmtDuration(sec?: number | null): string {
  if (!isNum(sec)) return DASH
  if (sec >= 86400) return `${Math.floor(sec / 86400)}d`
  if (sec >= 3600) return `${Math.floor(sec / 3600)}h`
  return `${Math.floor(sec / 60)}m`
}

export function fmtResetsIn(resetsAt: number, now: number): string {
  const d = resetsAt - now
  if (d <= 0) return DASH
  if (d >= 3600) return `${Math.floor(d / 3600)}h ${Math.floor((d % 3600) / 60)}m`
  return `${Math.floor(d / 60)}m`
}

export function fmtPct(p?: number | null): string {
  return isNum(p) ? `${Math.round(p)}%` : DASH
}

export function fmtClock(epochSec?: number | null): string {
  if (!isNum(epochSec)) return DASH
  const d = new Date(epochSec * 1000)
  return `${pad(d.getHours())}:${pad(d.getMinutes())}`
}
