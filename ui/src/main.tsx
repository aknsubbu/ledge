import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import './styles/wireframe.css'
import './styles/tokens.css'
import './styles/app.css'
import './styles/apple.css'
import { Root } from './app/Root'

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <Root />
  </StrictMode>,
)
