import { create } from 'zustand'
import type { ScreenName } from '../screens'

type UiState = {
  screen: ScreenName
  editing: boolean
  go: (s: ScreenName) => void
  setEditing: (b: boolean) => void
}

export const useUi = create<UiState>()((set) => ({
  screen: 'home',
  editing: false,
  go: (screen) => set({ screen, editing: false }),
  setEditing: (editing) => set({ editing }),
}))
