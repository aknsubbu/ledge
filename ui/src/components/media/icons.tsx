export type MediaIconName = 'prev' | 'play' | 'pause' | 'next' | 'shuffle' | 'repeat' | 'chevron'

const PATHS: Record<MediaIconName, string> = {
  prev: 'M11.5 6.5v11L3.8 12zM20.5 6.5v11L12.8 12z',
  play: 'M7 4.5v15L20 12z',
  pause: 'M6.5 4.5h3.8v15H6.5zM13.7 4.5h3.8v15h-3.8z',
  next: 'M3.5 6.5v11l7.7-5.5zM12.5 6.5v11l7.7-5.5z',
  shuffle: 'M3 7h3.5c5 0 6 10 11 10H21M3 17h3.5c1.6 0 2.8-1 3.8-2.5M13.7 9.5C14.7 8 15.9 7 17.5 7H21M18 4l3 3-3 3M18 14l3 3-3 3',
  repeat: 'M4 12V10a3 3 0 013-3h13M17 4l3 3-3 3M20 12v2a3 3 0 01-3 3H4M7 20l-3-3 3-3',
  chevron: 'M5 9l7 7 7-7',
}
const OUTLINED = new Set<MediaIconName>(['shuffle', 'repeat', 'chevron'])

export function MediaIcon({ name }: { name: MediaIconName }) {
  return (
    <svg className={OUTLINED.has(name) ? 'mi line' : 'mi'} data-icon={name} viewBox="0 0 24 24" aria-hidden="true">
      <path d={PATHS[name]} />
    </svg>
  )
}
