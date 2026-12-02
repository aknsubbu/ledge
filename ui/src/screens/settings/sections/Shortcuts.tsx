import { TextField, type SectionProps } from './shared'

export function Shortcuts({ d }: SectionProps) {
  const f = d.draft.focus
  return (
    <>
      <div className="m">Names of the Shortcuts that switch Focus on and off.</div>
      <TextField d={d} path="/focus/onShortcut" label="Focus on shortcut" value={f.onShortcut} optional />
      <TextField d={d} path="/focus/offShortcut" label="Focus off shortcut" value={f.offShortcut} optional />
    </>
  )
}
