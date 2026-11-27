import type { ComponentType } from 'react'
import type { ScreenName } from '../screens'

export type Rect = [number, number, number, number]
export type WidgetProps = { rect: Rect; editing: boolean }
export type WidgetModule = {
  Component: ComponentType<WidgetProps>
  defaultRect: Rect
  minSize: [number, number]
  go?: ScreenName
}
export type WidgetKey = 'clock' | 'next' | 'claude' | 'weather' | 'tasks' | 'focus' | 'battery' | 'system' | 'countdown' | 'note'
