import type { ReactNode } from 'react'
import { useStageViewport } from '../lib/pwa/viewport'
import { useUi } from '../store/ui'

const DESIGN_W = 1152
const DESIGN_H = 792

// Scales the 1152x792 logical stage to the viewport (wireframe fit(), generalised).
export function Fit({ children }: { children: ReactNode }) {
  const { scale } = useStageViewport()
  const screen = useUi((s) => s.screen)
  return (
    <div id="fit" style={{ width: DESIGN_W * scale, height: DESIGN_H * scale }}>
      <div
        id="pad"
        className={screen === 'home' ? 'onhome' : undefined}
        style={{ transform: `scale(${scale})` }}
      >
        {children}
      </div>
    </div>
  )
}
