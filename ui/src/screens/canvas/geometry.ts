// Pen pressure widens the stroke (1..5 px); every other input, or a zero-pressure pen, draws 2.5 px.
export function pressureToWidth(e: { pointerType: string; pressure: number }): number {
  return e.pointerType === 'pen' && e.pressure > 0 ? 1 + e.pressure * 4 : 2.5
}
