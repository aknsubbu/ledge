import { FieldError, NumberField, type SectionProps, useSettingsReadOnly } from './shared'

export function Approval({ d }: SectionProps) {
  const readOnly = useSettingsReadOnly()
  return (
    <>
      <div className="m">How long a Claude approval waits for you (10 to 120 seconds).</div>
      <NumberField d={d} path="/approvalTimeoutSec" label="Approval timeout (seconds)" value={d.draft.approvalTimeoutSec} />
      <label className="fld">
        <span>When the timeout passes</span>
        <select
          aria-label="When the timeout passes"
          disabled={readOnly}
          value={d.draft.onApprovalTimeout}
          onChange={(e) => d.set('/onApprovalTimeout', e.target.value)}
        >
          <option value="fallthrough">Fall back to terminal</option>
          <option value="deny">Auto-deny</option>
        </select>
        <FieldError d={d} path="/onApprovalTimeout" />
      </label>
    </>
  )
}
