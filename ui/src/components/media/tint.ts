import { useEffect, useState } from 'react'

export type Tint = [string, string]

type Rgb = [number, number, number]

function average(rgba: Uint8ClampedArray, from: number, to: number): Rgb | null {
  let r = 0
  let g = 0
  let b = 0
  let n = 0
  for (let i = from * 4; i < to * 4; i += 4) {
    if (rgba[i + 3]! < 128) continue
    r += rgba[i]!
    g += rgba[i + 1]!
    b += rgba[i + 2]!
    n++
  }
  return n === 0 ? null : [r / n, g / n, b / n]
}

// Scales a colour down until no channel is above `limit`, keeping its hue.
function darken([r, g, b]: Rgb, limit: number): string {
  const k = Math.min(1, limit / Math.max(r, g, b, 1))
  return `rgb(${Math.round(r * k)}, ${Math.round(g * k)}, ${Math.round(b * k)})`
}

// Top and bottom colours of the artwork, dark enough for white text. Null when there is nothing to sample.
export function tintFrom(rgba: Uint8ClampedArray): Tint | null {
  const pixels = Math.floor(rgba.length / 4)
  const all = average(rgba, 0, pixels)
  if (!all) return null
  const half = Math.floor(pixels / 2)
  return [darken(average(rgba, 0, half) ?? all, 130), darken(average(rgba, half, pixels) ?? all, 100)]
}

const cache = new Map<string, Tint | null>()

function sample(img: HTMLImageElement): Tint | null {
  try {
    const canvas = document.createElement('canvas')
    canvas.width = 8
    canvas.height = 8
    const ctx = canvas.getContext('2d')
    if (!ctx) return null
    ctx.drawImage(img, 0, 0, 8, 8)
    return tintFrom(ctx.getImageData(0, 0, 8, 8).data)
  } catch {
    return null
  }
}

// Samples each artwork once. Null until loaded, or when the image cannot be read.
export function useArtworkTint(url: string | undefined): Tint | null {
  const [, setLoaded] = useState<string>()
  useEffect(() => {
    if (!url || cache.has(url)) return
    const img = new Image()
    img.onload = () => {
      cache.set(url, sample(img))
      setLoaded(url)
    }
    img.src = url
    return () => {
      img.onload = null
    }
  }, [url])
  return (url ? cache.get(url) : null) ?? null
}
