// Shows the lines returned by server.logs. Reuses the #ap overlay styling like ConfirmDialog.
export function LogsModal({ title, lines, onClose }: { title: string; lines: string[]; onClose: () => void }) {
  return (
    <div id="ap" data-logs="" style={{ display: 'grid' }}>
      <div className="w">
        <div className="r">
          <b>{title} logs</b>
          <button type="button" className="t" onClick={onClose}>
            Close
          </button>
        </div>
        <pre>
          {lines.map((line, i) => (
            <span key={i}>
              {line}
              {'\n'}
            </span>
          ))}
        </pre>
      </div>
    </div>
  )
}
