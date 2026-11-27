// Pen pressure widens the stroke (1..5 px); every other input, or a zero-pressure pen, draws 2.5 px.
export function pressureToWidth(e: { pointerType: string; pressure: number }): number {
  return e.pointerType === 'pen' && e.pressure > 0 ? 1 + e.pressure * 4 : 2.5
}

// Contain-fit an image inside a box, centred. Scales by ratio so exact fits stay exact (no float drift).
export function fitImage(imgW: number, imgH: number, boxW: number, boxH: number): { x: number; y: number; w: number; h: number } {
  let w: number
  let h: number
  if (boxW / imgW <= boxH / imgH) {
    w = boxW
    h = (imgH * boxW) / imgW
  } else {
    h = boxH
    w = (imgW * boxH) / imgH
  }
  return { x: (boxW - w) / 2, y: (boxH - h) / 2, w, h }
}
