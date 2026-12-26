// The grey behind the drawing is CSS only (wireframe.css `canvas`), so the exported picture paints it in.
// Without it, black ink disappears when the picture is pasted somewhere dark.
const PAPER = '#f2f2f7'
// The Mac refuses a larger picture (CanvasPNG.maxBytes, 10 MB). Four base64 characters carry three bytes.
const MAX_CHARS = Math.floor((10 * 1024 * 1024) / 3) * 4

/** The drawing on its paper, as base64 PNG; null when the browser cannot give a second canvas. */
export function pictureBase64(drawing: HTMLCanvasElement): string | null {
  const out = document.createElement('canvas')
  // A screen full of photographs can be over the limit, so step down in size until it fits.
  for (let scale = 1; scale > 0.25; scale *= 0.75) {
    out.width = Math.round(drawing.width * scale)
    out.height = Math.round(drawing.height * scale)
    const c = out.getContext('2d')
    if (!c) return null
    c.fillStyle = PAPER
    c.fillRect(0, 0, out.width, out.height)
    c.drawImage(drawing, 0, 0, out.width, out.height)
    const url = out.toDataURL('image/png')
    const base64 = url.slice(url.indexOf(',') + 1)
    if (base64.length <= MAX_CHARS) return base64
  }
  return null
}
