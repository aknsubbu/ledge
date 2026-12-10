// Apple Clock face: 200x200 viewBox, numerals, white hands and an orange second hand.
export function handAngles(d: Date): { hour: number; minute: number; second: number } {
  const h = d.getHours() % 12
  const m = d.getMinutes()
  const s = d.getSeconds()
  return { hour: h * 30 + m * 0.5, minute: m * 6 + s * 0.1, second: s * 6 }
}

const point = (deg: number, r: number) => {
  const a = (deg * Math.PI) / 180
  return [100 + r * Math.sin(a), 100 - r * Math.cos(a)] as const
}

const TICKS = Array.from({ length: 60 }, (_, i) => i).filter((i) => i % 5 !== 0)
const NUMBERS = Array.from({ length: 12 }, (_, i) => i + 1)

function Hand({ deg, from, to, width, color }: { deg: number; from: number; to: number; width: number; color: string }) {
  const [x1, y1] = point(deg, from)
  const [x2, y2] = point(deg, to)
  return <line x1={x1} y1={y1} x2={x2} y2={y2} stroke={color} strokeWidth={width} strokeLinecap="round" />
}

export function Dial({ date }: { date: Date }) {
  const a = handAngles(date)
  return (
    <svg className="dial" viewBox="0 0 200 200" aria-hidden="true">
      <circle cx="100" cy="100" r="99" fill="#000" />
      <circle cx="100" cy="100" r="98.5" fill="none" stroke="#ffffff1c" />
      {TICKS.map((i) => (
        <Hand key={i} deg={i * 6} from={90} to={95} width={1.4} color="#ffffff40" />
      ))}
      {NUMBERS.map((n) => {
        const [x, y] = point(n * 30, 76)
        return (
          <text key={n} x={x} y={y + 8.5} textAnchor="middle">
            {n}
          </text>
        )
      })}
      <Hand deg={a.hour} from={0} to={18} width={3.5} color="#fff" />
      <Hand deg={a.hour} from={18} to={50} width={8} color="#fff" />
      <Hand deg={a.minute} from={0} to={18} width={3.5} color="#fff" />
      <Hand deg={a.minute} from={18} to={78} width={6.5} color="#fff" />
      <circle cx="100" cy="100" r="5.5" fill="#fff" />
      <Hand deg={a.second} from={-18} to={84} width={2.2} color="#ff9f0a" />
      <circle cx="100" cy="100" r="3.8" fill="#ff9f0a" />
      <circle cx="100" cy="100" r="1.5" fill="#000" />
    </svg>
  )
}
