// The grey behind the drawing is CSS only (wireframe.css `canvas`), so the exported picture paints it in.
// Without it, black ink disappears when the picture is pasted somewhere dark.
const PAPER = '#f2f2f7'

/** The drawing on its paper, as base64 PNG; null when the browser cannot give a second canvas. */
export function pictureBase64(drawing: HTMLCanvasElement): string | null {
  const out = document.createElement('canvas')
  out.width = drawing.width
  out.height = drawing.height
  const c = out.getContext('2d')
  if (!c) return null
  c.fillStyle = PAPER
  c.fillRect(0, 0, out.width, out.height)
  c.drawImage(drawing, 0, 0)
  const url = out.toDataURL('image/png')
  return url.slice(url.indexOf(',') + 1)
}
