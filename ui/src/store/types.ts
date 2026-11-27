// The only store file that imports generated type names.
import type {
  AppInfoSliceEnvelope,
  AudioSliceEnvelope,
  CalendarSliceEnvelope,
  CameraSliceEnvelope,
  ClaudeSliceEnvelope,
  ClipboardSliceEnvelope,
  DisplaySliceEnvelope,
  FocusSliceEnvelope,
  LanSliceEnvelope,
  LayoutSliceEnvelope,
  MediaSliceEnvelope,
  ModesSliceEnvelope,
  NoteSliceEnvelope,
  PermissionsSliceEnvelope,
  PowerSliceEnvelope,
  ProcsSliceEnvelope,
  RemindersSliceEnvelope,
  ReposSliceEnvelope,
  ServersSliceEnvelope,
  SettingsSliceEnvelope,
  SystemSliceEnvelope,
  TimerSliceEnvelope,
  UsageSliceEnvelope,
  WeatherSliceEnvelope,
  WindowsSliceEnvelope,
} from '../contract'

export type { SliceName } from '../contract'
import type { SliceName } from '../contract'

type EnvelopeOf = {
  system: SystemSliceEnvelope
  procs: ProcsSliceEnvelope
  servers: ServersSliceEnvelope
  repos: ReposSliceEnvelope
  claude: ClaudeSliceEnvelope
  usage: UsageSliceEnvelope
  calendar: CalendarSliceEnvelope
  reminders: RemindersSliceEnvelope
  weather: WeatherSliceEnvelope
  power: PowerSliceEnvelope
  media: MediaSliceEnvelope
  audio: AudioSliceEnvelope
  display: DisplaySliceEnvelope
  focus: FocusSliceEnvelope
  windows: WindowsSliceEnvelope
  clipboard: ClipboardSliceEnvelope
  camera: CameraSliceEnvelope
  permissions: PermissionsSliceEnvelope
  layout: LayoutSliceEnvelope
  settings: SettingsSliceEnvelope
  modes: ModesSliceEnvelope
  note: NoteSliceEnvelope
  timer: TimerSliceEnvelope
  lan: LanSliceEnvelope
  appinfo: AppInfoSliceEnvelope
}

export type SliceData<K extends SliceName> = NonNullable<EnvelopeOf[K]['data']>

export type SliceStatus = 'ok' | 'loading' | 'denied' | 'unavailable' | 'error'

// Wire envelope as stored; data is typed per slice at the read site (useSlice).
export type RawEnvelope = {
  rev: number
  status: SliceStatus
  message?: string
  updatedAt: number
  data?: unknown
}

export type SliceState<K extends SliceName> = {
  status: SliceStatus
  message?: string
  data?: SliceData<K>
  stale: boolean
  updatedAt?: number
}

export type ActionResult =
  | { ok: true; data?: unknown }
  | { ok: false; error: { code: string; message: string } }
