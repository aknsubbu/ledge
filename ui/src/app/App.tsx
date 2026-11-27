import { lazy, Suspense, useEffect, useMemo } from 'react'
import { ConfirmDialog } from '../components/ConfirmDialog'
import { Toast } from '../components/Toast'
import { ApprovalModal } from '../components/approval/ApprovalModal'
import { MiniBar } from '../components/media/MiniBar'
import { Sheet } from '../components/media/Sheet'
import { PwaRuntime } from '../lib/pwa/PwaRuntime'
import { screens } from '../screens'
import { startStore } from '../store/store'
import { useUi } from '../store/ui'
import { Fit } from './FitStage'
import Nav from './Nav'

export default function App() {
  useEffect(() => startStore(), [])
  const screen = useUi((s) => s.screen)
  const Screen = useMemo(() => lazy(screens[screen].load), [screen])
  return (
    <>
      <PwaRuntime />
      <Fit>
        <Nav />
        <Suspense fallback={null}>
          <Screen />
        </Suspense>
        <div id="gal" />
        <MiniBar />
        <Sheet />
        <ApprovalModal />
        <ConfirmDialog />
        <Toast />
      </Fit>
    </>
  )
}
