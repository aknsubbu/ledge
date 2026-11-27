import { act, useCanAct, useSlice } from '../../store/store'
import { Actions } from './Actions'
import { Dock } from './Dock'
import { Modes } from './Modes'
import { Tiles } from './Tiles'
import { VSlider } from './VSlider'
import { WindowMap } from './WindowMap'
import './mac.css'

// Mac screen: mode presets, tiles, volume and brightness, window map, dock and system actions.
export default function Screen() {
  return (
    <section id="mac" className="on" data-screen="mac">
      <Modes />
      <div className="mrow">
        <Tiles />
        <Volume />
        <Brightness />
        <WindowMap />
      </div>
      <Dock />
      <Actions />
    </section>
  )
}

function Volume() {
  const canAct = useCanAct()
  const audio = useSlice('audio')
  const value = audio.data?.outputVolume
  return (
    <VSlider
      label="Volume"
      value={value}
      disabled={!canAct}
      title={canAct ? undefined : 'View-only device'}
      onCommit={async (v) => (await act('audio.setVolume', { value: v })).ok}
    />
  )
}

// Hidden entirely when the display has no software brightness (external or unknown).
function Brightness() {
  const canAct = useCanAct()
  const display = useSlice('display')
  const value = display.data?.brightness
  if (value === undefined) return null
  return (
    <VSlider
      label="Bright"
      value={value}
      disabled={!canAct}
      title={canAct ? undefined : 'View-only device'}
      onCommit={async (v) => (await act('display.setBrightness', { value: v })).ok}
    />
  )
}
