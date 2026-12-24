import { lazy, Suspense } from 'react'
import App from './App'

const Pair = lazy(() => import('../screens/pair/Pair'))
// Lazy so the dashboard's first load does not carry the settings screen.
const HostApp = lazy(() => import('./HostApp'))

// /pair is a separate entry: it renders before the store, auth or snapshot are touched.
export function Root() {
  if (window.location.pathname === '/pair') {
    return (
      <Suspense fallback={null}>
        <Pair />
      </Suspense>
    )
  }
  // The Mac app asks for this view; it is never inferred from the connection being local.
  if (new URLSearchParams(window.location.search).get('view') === 'host') {
    return (
      <Suspense fallback={null}>
        <HostApp />
      </Suspense>
    )
  }
  return <App />
}
