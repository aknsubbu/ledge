import { StringList, type SectionProps } from './shared'

export function Dock({ d }: SectionProps) {
  return (
    <>
      <div className="m">Bundle ids shown on the Mac screen dock (up to 8).</div>
      <StringList d={d} path="/dock" items={d.draft.dock} label="Dock app" max={8} placeholder="app" />
    </>
  )
}
