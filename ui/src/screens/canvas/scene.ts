// What is on the canvas, kept as strokes rather than pixels: a screen-sized picture is about 15 MB,
// too much to copy for every undo step on a tablet.
export type Segment = { x0: number; y0: number; x1: number; y1: number; width: number }
export type Stroke = { color: string; segments: Segment[] }
export type Scene = { w: number; h: number; image: HTMLImageElement | null; strokes: Stroke[] }

export const BLANK: Scene = { w: 1004, h: 570, image: null, strokes: [] }

// What Claude's current models keep: a long edge of 2576px and 4784 squares of 28px. They shrink anything larger.
const MAX_EDGE = 2576
const MAX_PATCHES = 4784
const patches = (w: number, h: number) => Math.ceil(w / 28) * Math.ceil(h / 28)

/** The sheet for a grabbed screen: its own size, shrunk in proportion only if Claude would shrink it anyway. */
export function pictureSize(w: number, h: number): { w: number; h: number } {
  let scale = Math.min(1, MAX_EDGE / Math.max(w, h), Math.sqrt((MAX_PATCHES * 28 * 28) / (w * h)))
  // Squares along an edge round up, so the area alone can still be a row or column over.
  while (patches(Math.round(w * scale), Math.round(h * scale)) > MAX_PATCHES) scale *= 0.995
  return { w: Math.round(w * scale), h: Math.round(h * scale) }
}

export function drawSegment(c: CanvasRenderingContext2D, color: string, s: Segment) {
  c.lineCap = 'round'
  c.lineWidth = s.width
  c.strokeStyle = color
  // One path per stretch: stroking the whole line again would repaint it at the newest width.
  c.beginPath()
  c.moveTo(s.x0, s.y0)
  // A line of no length paints nothing, so a tap gets a hair of length to make its dot.
  c.lineTo(s.x0 === s.x1 && s.y0 === s.y1 ? s.x1 + 0.01 : s.x1, s.y1)
  c.stroke()
}

export function paint(canvas: HTMLCanvasElement, c: CanvasRenderingContext2D, scene: Scene) {
  // Setting either size wipes the canvas, even to the value it already has.
  if (canvas.width !== scene.w || canvas.height !== scene.h) {
    canvas.width = scene.w
    canvas.height = scene.h
  }
  // The stylesheet fits the sheet to its card from these.
  canvas.style.setProperty('--w', String(scene.w))
  canvas.style.setProperty('--h', String(scene.h))
  c.clearRect(0, 0, scene.w, scene.h)
  if (scene.image) {
    c.imageSmoothingQuality = 'high'
    c.drawImage(scene.image, 0, 0, scene.w, scene.h)
  }
  for (const stroke of scene.strokes) for (const segment of stroke.segments) drawSegment(c, stroke.color, segment)
}
