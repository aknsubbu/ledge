// A two-note chime. It plays only through an `ambient` audio session, which mixes with other audio and follows
// the iPad's silent setting. Without that API it stays silent rather than interrupt music.

const preferenceKey = 'ledge.chime'
const minimumGapMs = 2000
const notesHz = [880, 1320]
const noteSeconds = 0.12
const rampSeconds = 0.01
const peakGain = 0.15
const resumeLimitMs = 1000

let context: AudioContext | undefined
let unlocked = false
let lastPlayed = -Infinity
let memoryPreference = true
const listeners = new Set<() => void>()
const publish = () => listeners.forEach((listener) => listener())

export function chimeSupported(): boolean {
  return 'audioSession' in navigator && typeof AudioContext === 'function'
}

export function chimeOn(): boolean {
  try {
    return localStorage.getItem(preferenceKey) !== 'off'
  } catch {
    return memoryPreference
  }
}

export function setChimeOn(on: boolean): void {
  memoryPreference = on
  try {
    localStorage.setItem(preferenceKey, on ? 'on' : 'off')
  } catch {
    // Keep the switch usable in private browsing.
  }
  publish()
}

export function chimeUnlocked(): boolean {
  return unlocked
}

export function subscribeChime(listener: () => void): () => void {
  listeners.add(listener)
  return () => {
    listeners.delete(listener)
  }
}

// Call from a tap: iOS lets a context start only inside one, so nothing may be awaited before resume().
export async function unlockChime(): Promise<void> {
  if (unlocked || !chimeSupported()) return
  try {
    if (!context) {
      // The session type has to be set before the context exists.
      ;(navigator as Navigator & { audioSession: { type: string } }).audioSession.type = 'ambient'
      context = new AudioContext()
    }
    await context.resume()
    if (context.state !== 'running') return
    unlocked = true
    void context.suspend()
    publish()
  } catch {
    // Stay locked; the next tap tries again.
  }
}

// False when iOS won't give the audio back: after a lock or a call it can hold a context, or never answer.
async function resumed(audio: AudioContext): Promise<boolean> {
  let limit: ReturnType<typeof setTimeout> | undefined
  const gaveUp = new Promise<void>((done) => (limit = setTimeout(done, resumeLimitMs)))
  try {
    await Promise.race([audio.resume(), gaveUp])
    return audio.state === 'running'
  } catch {
    return false
  } finally {
    clearTimeout(limit)
  }
}

function note(audio: AudioContext, hz: number, at: number) {
  const oscillator = audio.createOscillator()
  const gain = audio.createGain()
  oscillator.type = 'sine'
  oscillator.frequency.value = hz
  gain.gain.setValueAtTime(0, at)
  gain.gain.linearRampToValueAtTime(peakGain, at + rampSeconds)
  gain.gain.setValueAtTime(peakGain, at + noteSeconds - rampSeconds)
  gain.gain.linearRampToValueAtTime(0, at + noteSeconds)
  oscillator.connect(gain).connect(audio.destination)
  oscillator.start(at)
  oscillator.stop(at + noteSeconds)
  return oscillator
}

export async function playChime(): Promise<void> {
  const audio = context
  if (!audio || !unlocked || !chimeOn()) return
  const now = Date.now()
  if (now - lastPlayed < minimumGapMs) return
  lastPlayed = now
  if (!(await resumed(audio))) {
    // Bring the hint back: the next tap gets the audio again.
    unlocked = false
    publish()
    return
  }
  try {
    const start = audio.currentTime
    const notes = notesHz.map((hz, i) => note(audio, hz, start + i * noteSeconds))
    notes[notes.length - 1]!.onended = () => void audio.suspend()
  } catch {
    // A chime that can't play is not worth an error on the dashboard.
  }
}
