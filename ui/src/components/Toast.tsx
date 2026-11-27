import { useToast } from '../store/store'

export function Toast() {
  const message = useToast((s) => s.message)
  return (
    <div id="toast" style={{ display: message ? 'block' : 'none' }}>
      {message}
    </div>
  )
}
