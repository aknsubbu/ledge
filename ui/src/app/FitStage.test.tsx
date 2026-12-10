import { expect, test } from 'vitest'
import { renderScreen } from '../test/harness'
import { Fit } from './FitStage'

test('stage has a wallpaper element behind the content', () => {
  renderScreen(
    <Fit>
      <span />
    </Fit>,
  )
  expect(document.querySelector('#pad > #wall:first-child')).toBeTruthy()
})
