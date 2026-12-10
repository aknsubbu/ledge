import type { CalendarEvent } from '../../contract'

export type Block = { event: CalendarEvent; top: number; height: number; lane: number; lanes: number }

const MIN_HEIGHT = 44 // still tappable

// Places timed events on an hour grid. Events whose blocks would overlap on screen (not just in time,
// because short ones are drawn taller) sit side by side.
export function dayBlocks(events: CalendarEvent[], hourPx: number): { startHour: number; endHour: number; blocks: Block[] } {
  const timed = events.filter((e) => !e.allDay).sort((a, b) => a.start - b.start || a.end - b.end)
  if (timed.length === 0) return { startHour: 0, endHour: 0, blocks: [] }

  const base = new Date(timed[0]!.start * 1000)
  base.setMinutes(0, 0, 0)
  const startHour = base.getHours()
  const blocks: Block[] = timed.map((event) => ({
    event,
    top: ((event.start - base.getTime() / 1000) / 3600) * hourPx,
    height: Math.max(MIN_HEIGHT, ((event.end - event.start) / 3600) * hourPx),
    lane: 0,
    lanes: 1,
  }))

  // A cluster is a run of blocks that touch each other; all of them split the width the same way.
  let cluster: Block[] = []
  let laneBottoms: number[] = []
  let clusterBottom = 0
  const close = () => {
    for (const b of cluster) b.lanes = laneBottoms.length
    cluster = []
    laneBottoms = []
  }
  for (const b of blocks) {
    if (cluster.length > 0 && b.top >= clusterBottom) close()
    const free = laneBottoms.findIndex((bottom) => bottom <= b.top)
    b.lane = free === -1 ? laneBottoms.length : free
    laneBottoms[b.lane] = b.top + b.height
    clusterBottom = Math.max(...laneBottoms)
    cluster.push(b)
  }
  close()

  const bottom = Math.max(...blocks.map((b) => b.top + b.height))
  return { startHour, endHour: startHour + Math.ceil(bottom / hourPx), blocks }
}
