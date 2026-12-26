// Once a Pencil has drawn here, a touch is a resting hand. Remembered until Ledge is closed on the iPad,
// so fingers draw again after reopening it.
const KEY = 'ledge.canvas.pencil'

// Storage can be blocked; fingers then keep drawing.
export function pencilUsed(): boolean {
  try {
    return sessionStorage.getItem(KEY) === '1'
  } catch {
    return false
  }
}

export function notePencil(): void {
  try {
    sessionStorage.setItem(KEY, '1')
  } catch {
    // Not remembered; a touch still cannot interrupt the Pencil while it is down.
  }
}
