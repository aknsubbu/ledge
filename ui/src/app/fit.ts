export function fitScale(innerWidth: number, innerHeight: number, designW = 1152, designH = 792): number {
  return Math.min(innerWidth / designW, innerHeight / designH, 1.5)
}

// The stage keeps the design's scale and grows along whichever axis has room, so it always fills the window.
export function stageSize(innerWidth: number, innerHeight: number) {
  const scale = fitScale(innerWidth, innerHeight)
  if (scale <= 0) return { scale: 1, width: 1152, height: 792 }
  return { scale, width: innerWidth / scale, height: innerHeight / scale }
}
