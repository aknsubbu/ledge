import { Activity, lazy, Suspense, useEffect, useMemo } from 'react'
import { ConfirmDialog } from '../components/ConfirmDialog'
import { Toast } from '../components/Toast'
import { ApprovalModal } from '../components/approval/ApprovalModal'
import { MiniBar } from '../components/media/MiniBar'
import { Sheet } from '../components/media/Sheet'
import { ChimeRuntime } from '../lib/chime/ChimeRuntime'
import { NightRuntime } from '../lib/night/NightRuntime'
import { PwaRuntime } from '../lib/pwa/PwaRuntime'
import { screens } from '../screens'
import { startStore } from '../store/store'
import { useUi } from '../store/ui'
import { Fit } from './FitStage'
import Nav from './Nav'
import { RequestBanner } from './RequestBanner'

const Canvas = lazy(screens.canvas.load)

export default function App() {
  useEffect(() => startStore(), [])
  const screen = useUi((s) => s.screen)
  const Screen = useMemo(() => lazy(screens[screen].load), [screen])
  return (
    <>
      <PwaRuntime />
      <ChimeRuntime />
      <NightRuntime />
      <Fit>
        <Nav />
        <Suspense fallback={null}>
          {screen !== 'canvas' && <Screen />}
        </Suspense>
        <Suspense fallback={null}>
          <Activity mode={screen === 'canvas' ? 'visible' : 'hidden'}>
            <Canvas />
          </Activity>
        </Suspense>
        <div id="gal" />
        <MiniBar />
        <RequestBanner />
        <Sheet />
        <ApprovalModal />
        <ConfirmDialog />
        <Toast />
      </Fit>
    </>
  )
}
