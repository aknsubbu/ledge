import { lazy, Suspense } from 'react'
import App from './App'

const Pair = lazy(() => import('../screens/pair/Pair'))

// /pair is a separate entry: it renders before the store, auth or snapshot are touched.
export function Root() {
  if (window.location.pathname === '/pair') {
    return (
      <Suspense fallback={null}>
        <Pair />
      </Suspense>
    )
  }
  return <App />
}
