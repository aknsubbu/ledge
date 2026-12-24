import { create } from 'zustand'
import type { ScreenName } from '../screens'

type UiState = {
  screen: ScreenName
  editing: boolean
  /** A settings page someone asked for; the settings screen opens it and clears this. */
  settingsSection?: string
  showSettingsSection: (id: string) => void
  go: (s: ScreenName) => void
  setEditing: (b: boolean) => void
}

export const useUi = create<UiState>()((set) => ({
  screen: 'home',
  editing: false,
  showSettingsSection: (settingsSection) => set({ settingsSection }),
  go: (screen) => set({ screen, editing: false }),
  setEditing: (editing) => set({ editing }),
}))
