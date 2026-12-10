import { StatusGate } from '../../components/StatusGate'
import type { SystemSlice } from '../../contract'
import { fmtBytes, fmtPct } from '../../lib/format'
import type { ScreenName } from '../../screens'
import { netBarPct } from '../../screens/dev/logic'
import { useSlice } from '../../store/store'
import { Gauge } from '../shared/Gauge'
import { sizeOf, type Size } from '../shared/size'
import type { Rect, WidgetProps } from '../types'
import './system.css'

export const defaultRect: Rect = [0, 0, 2, 1]
export const minSize: [number, number] = [1, 1]
export const go: ScreenName = 'dev'

export function Component({ rect = defaultRect }: Partial<WidgetProps>) {
  const system = useSlice('system')
  const size = sizeOf(rect)
  return (
    <StatusGate slice={system} label="System" variant="widget">
      {(d) => <Stats d={d} size={size} />}
    </StatusGate>
  )
}

function Ring({ label, pct, color, text }: { label: string; pct: number | null; color: string; text: string }) {
  return (
    <div className="sy-item">
      <Gauge pct={pct} color={color} stroke={12}>
        <b>{text}</b>
      </Gauge>
      <small className="caps">{label}</small>
    </div>
  )
}

// A section the Mac did not report shows "—" and an empty ring.
function Stats({ d, size }: { d: Partial<SystemSlice>; size: Size }) {
  const { cpu, mem, disk, net, cores } = d
  const memPct = mem?.totalBytes ? (mem.usedBytes / mem.totalBytes) * 100 : null
  const diskPct = disk?.totalBytes ? (1 - disk.freeBytes / disk.totalBytes) * 100 : null
  const withNetRing = size === 'w' || size === 'xl'
  const withNetLine = size === 'm' || size === 'l'
  return (
    <div className="wg wg-system" data-size={size}>
      <div className="sy-head">
        <span>System</span>
        {withNetLine ? (
          <small>{net ? `↓ ${fmtBytes(net.downBps)}/s  ↑ ${fmtBytes(net.upBps)}/s` : '—'}</small>
        ) : (
          size !== 's' && size !== 't' && cores !== undefined && <small>{`${cores} cores`}</small>
        )}
      </div>
      <div className="sy-rings">
        <Ring label="CPU" pct={cpu?.pct ?? null} color="var(--green)" text={fmtPct(cpu?.pct)} />
        {size !== 's' && (
          <>
            <Ring label="Mem" pct={memPct} color="var(--orange)" text={fmtPct(memPct)} />
            <Ring label="Disk" pct={diskPct} color="var(--blue)" text={fmtPct(diskPct)} />
          </>
        )}
        {withNetRing && (
          <Ring
            label="Net"
            pct={net ? netBarPct(net.downBps) : null}
            color="var(--purple)"
            text={net ? fmtBytes(net.downBps) : '—'}
          />
        )}
      </div>
      {size === 'xl' && cpu && cpu.perCore.length > 0 && (
        <div className="sy-cores" aria-label="Load per core">
          {cpu.perCore.map((pct, i) => (
            <i key={i} style={{ height: `${Math.min(100, Math.max(0, pct))}%` }} />
          ))}
        </div>
      )}
    </div>
  )
}
