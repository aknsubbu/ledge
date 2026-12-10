import type { ReactNode } from 'react'
import { fmtBytes, fmtPct } from '../../lib/format'
import { useSlice } from '../../store/store'
import { Gauge } from '../../widgets/shared/Gauge'
import { netBarPct, pressureLabel } from './logic'

const DASH = '—'
const GB = 1024 ** 3

function Tile({ label, color, value, sub, pct }: { label: string; color: string; value: ReactNode; sub: ReactNode; pct: number | null }) {
  return (
    <div className="w st">
      <div className="st-text">
        <div className="l">{label}</div>
        <div className="mid">{value}</div>
        <div className="m">{sub}</div>
      </div>
      {pct !== null && <Gauge pct={pct} color={color} stroke={13} />}
    </div>
  )
}

// Four stat tiles from the `system` slice. Anything not ok or absent renders "—", never zero.
export default function Stats() {
  const sys = useSlice('system')
  const d = sys.status === 'ok' ? sys.data : undefined

  const cpu = d?.cpu.pct
  const used = d?.mem.usedBytes
  const memTotal = d?.mem.totalBytes
  const free = d?.disk.freeBytes
  const diskTotal = d?.disk.totalBytes
  const down = d?.net.downBps
  const up = d?.net.upBps

  return (
    <div className="four">
      <Tile
        label="CPU"
        color="var(--green)"
        value={fmtPct(cpu)}
        sub={d ? `${d.cores} cores` : DASH}
        pct={cpu ?? null}
      />
      <Tile
        label="Memory"
        color="var(--orange)"
        value={fmtBytes(used)}
        sub={d && memTotal !== undefined ? `of ${Math.round(memTotal / GB)} · pressure ${pressureLabel(d.mem.pressure)}` : DASH}
        pct={used !== undefined && memTotal ? (used / memTotal) * 100 : null}
      />
      <Tile
        label="Disk"
        color="var(--blue)"
        value={fmtBytes(free)}
        sub={diskTotal !== undefined ? `free of ${Math.round(diskTotal / GB)}` : DASH}
        pct={free !== undefined && diskTotal ? (1 - free / diskTotal) * 100 : null}
      />
      <Tile
        label="Network"
        color="var(--purple)"
        value={down === undefined ? DASH : `${fmtBytes(down)}/s`}
        sub={down === undefined || up === undefined ? DASH : `down · ${fmtBytes(up)} up`}
        pct={down === undefined ? null : netBarPct(down)}
      />
    </div>
  )
}
