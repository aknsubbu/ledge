export function fitScale(innerWidth: number, innerHeight: number, designW = 1152, designH = 792): number {
  return Math.min(innerWidth / designW, innerHeight / designH, 1.5)
}
