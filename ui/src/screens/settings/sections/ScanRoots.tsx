import { StringList, type SectionProps } from './shared'

export function ScanRoots({ d }: SectionProps) {
  return (
    <>
      <div className="m">Folders searched for git repositories.</div>
      <StringList d={d} path="/scanRoots" items={d.draft.scanRoots ?? []} label="Scan root" placeholder="folder" />
    </>
  )
}
