import { create } from 'zustand'

// Whether the media sheet (#media) is open. MiniBar opens it; Sheet closes it.
type MediaState = {
  up: boolean
  set: (b: boolean) => void
}

export const useMediaStore = create<MediaState>()((set) => ({
  up: false,
  set: (up) => set({ up }),
}))
