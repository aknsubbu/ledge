import { useEffect, useState } from 'react'
import { fitScale } from '../../app/fit'

export type StageViewport = { width: number; height: number; scale: number }

// Stub until L3 refines it: visualViewport when present, else the window size.
function read(): StageViewport {
  const vv = window.visualViewport
  const width = vv?.width ?? window.innerWidth
  const height = vv?.height ?? window.innerHeight
  return { width, height, scale: fitScale(width, height) }
}

export function useStageViewport(): StageViewport {
  const [vp, setVp] = useState(read)
  useEffect(() => {
    const on = () => setVp(read())
    window.addEventListener('resize', on)
    window.visualViewport?.addEventListener('resize', on)
    return () => {
      window.removeEventListener('resize', on)
      window.visualViewport?.removeEventListener('resize', on)
    }
  }, [])
  return vp
}
