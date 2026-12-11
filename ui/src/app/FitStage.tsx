import type { CSSProperties, ReactNode } from 'react'
import { useStageViewport } from '../lib/pwa/viewport'
import { useUi } from '../store/ui'
import { stageSize } from './fit'

// Scales the logical stage (at least 1152x792) to the viewport (wireframe fit(), generalised).
export function Fit({ children }: { children: ReactNode }) {
  const viewport = useStageViewport()
  const stage = stageSize(viewport.width, viewport.height)
  const screen = useUi((s) => s.screen)
  return (
    <div id="fit" style={{ width: stage.width * stage.scale, height: stage.height * stage.scale }}>
      <div
        id="pad"
        className={screen === 'home' ? 'onhome' : undefined}
        style={{
          width: stage.width,
          height: stage.height,
          transform: `scale(${stage.scale})`,
          '--min-touch-size': `${44 / Math.min(1, stage.scale)}px`,
        } as CSSProperties}
      >
        <div id="wall" aria-hidden="true" />
        {children}
      </div>
    </div>
  )
}
