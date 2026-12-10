import { useId } from 'react'
import type { IconName } from './logic'

const Cloud = ({ fill = '#f2f2f7', transform }: { fill?: string; transform?: string }) => (
  <g fill={fill} transform={transform}>
    <circle cx="10.5" cy="20" r="5.5" />
    <circle cx="16.5" cy="15.5" r="7" />
    <circle cx="23" cy="20.5" r="5" />
    <rect x="10.5" y="18" width="12.5" height="7.5" />
  </g>
)

const Sun = ({ rays, width, transform }: { rays: string; width: number; transform?: string }) => (
  <g transform={transform}>
    <circle cx="16" cy="16" r="6.4" fill="#ffd60a" />
    <path d={rays} stroke="#ffd60a" strokeWidth={width} strokeLinecap="round" />
  </g>
)

const FULL_RAYS = 'M16 3.6v3.2M16 25.2v3.2M3.6 16h3.2M25.2 16h3.2M7.2 7.2l2.3 2.3M22.5 22.5l2.3 2.3M24.8 7.2l-2.3 2.3M9.5 22.5l-2.3 2.3'
const PEEK_RAYS = 'M16 3.6v3.2M3.6 16h3.2M25.2 16h3.2M7.2 7.2l2.3 2.3M24.8 7.2l-2.3 2.3M9.5 22.5l-2.3 2.3'

function Crescent({ transform }: { transform?: string }) {
  const id = useId()
  return (
    <g transform={transform}>
      <mask id={id}>
        <rect width="32" height="32" fill="#fff" />
        <circle cx="21.5" cy="10" r="8.2" fill="#000" />
      </mask>
      <circle cx="14.5" cy="16.5" r="10.5" fill="#f5f1de" mask={`url(#${id})`} />
    </g>
  )
}

function Horizon({ rising }: { rising: boolean }) {
  return (
    <>
      <path d="M8.5 22a7.5 7.5 0 0115 0z" fill="#ff9f0a" />
      <path
        d={rising ? 'M16 11V4.5M12.6 7.8L16 4.5l3.4 3.3' : 'M16 4v6.5M12.6 7.5L16 10.8l3.4-3.3'}
        stroke="#fff"
        strokeWidth="2.2"
        strokeLinecap="round"
        strokeLinejoin="round"
        fill="none"
      />
      <path d="M5.2 14.6l2 1.6M26.8 14.6l-2 1.6" stroke="#ff9f0a" strokeWidth="2.2" strokeLinecap="round" />
      <path d="M3.5 25.5h25" stroke="#fff" strokeWidth="2.2" strokeLinecap="round" />
    </>
  )
}

function Art({ name }: { name: IconName }) {
  const high = 'translate(0,-5)'
  switch (name) {
    case 'sun':
      return <Sun rays={FULL_RAYS} width={2.3} />
    case 'moon':
      return (
        <>
          <Crescent />
          <path d="M24.5 19.5l.7 1.6 1.6.7-1.6.7-.7 1.6-.7-1.6-1.6-.7 1.6-.7z" fill="#f5f1de" />
        </>
      )
    case 'cloud':
      return <Cloud transform="translate(0,-1)" />
    case 'suncloud':
      return (
        <>
          <Sun rays={PEEK_RAYS} width={2.6} transform="translate(-2.5,-4) scale(.78)" />
          <Cloud transform="translate(3.2,2.6) scale(.9)" />
        </>
      )
    case 'mooncloud':
      return (
        <>
          <Crescent transform="translate(-1,-2) scale(.72)" />
          <Cloud fill="#e9e9ee" transform="translate(3.2,2.6) scale(.9)" />
        </>
      )
    case 'rain':
      return (
        <>
          <Cloud transform={high} />
          <path d="M11.5 24.5l-1.6 4M17 24.5l-1.6 4M22.5 24.5l-1.6 4" stroke="#40c8e0" strokeWidth="2.4" strokeLinecap="round" />
        </>
      )
    case 'drizzle':
      return (
        <>
          <Cloud transform={high} />
          <g fill="#40c8e0">
            <circle cx="11" cy="25.5" r="1.4" />
            <circle cx="16.5" cy="27.5" r="1.4" />
            <circle cx="22" cy="25.5" r="1.4" />
            <circle cx="13.5" cy="29.5" r="1.2" />
            <circle cx="19.5" cy="29.8" r="1.2" />
          </g>
        </>
      )
    case 'snow':
      return (
        <>
          <Cloud transform={high} />
          <g stroke="#fff" strokeWidth="1.6" strokeLinecap="round">
            <path d="M11 24v5M8.8 26.5h4.4M9.4 24.9l3.2 3.2M12.6 24.9l-3.2 3.2" />
            <path d="M21.5 24v5M19.3 26.5h4.4M19.9 24.9l3.2 3.2M23.1 24.9l-3.2 3.2" />
          </g>
          <circle cx="16.3" cy="27.5" r="1.4" fill="#fff" />
        </>
      )
    case 'bolt':
      return (
        <>
          <Cloud fill="#e5e5ea" transform={high} />
          <path d="M17.6 21.5l-5.2 6.4h3.6l-1.6 4.1 6-7h-3.7l1.9-3.5z" fill="#ffd60a" />
        </>
      )
    case 'fog':
      return (
        <>
          <Cloud transform={high} />
          <path d="M7 25h18M10 29h14" stroke="#c7c7cc" strokeWidth="2.2" strokeLinecap="round" />
        </>
      )
    case 'sunset':
      return <Horizon rising={false} />
    case 'sunrise':
      return <Horizon rising />
  }
}

export function WeatherIcon({ name, className }: { name: IconName; className?: string }) {
  return (
    <svg className={className ? `wi ${className}` : 'wi'} data-icon={name} viewBox="0 0 32 32" aria-hidden="true">
      <Art name={name} />
    </svg>
  )
}
