import { TextField, type SectionProps } from './shared'

export function Display({ d }: SectionProps) {
  const disp = d.draft.display
  return (
    <>
      <div className="m">Display names. Leave empty to use the largest screen.</div>
      <TextField d={d} path="/display/target" label="Ledge display" value={disp.target} optional />
      <TextField d={d} path="/display/windowsTarget" label="Window map display" value={disp.windowsTarget} optional />
    </>
  )
}
