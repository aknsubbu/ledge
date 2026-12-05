import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { createRequire } from 'node:module'

const uiPublic = new URL('../ui/public/', import.meta.url)
const assets = [
  ['apple-touch-icon.png', 180],
  ['icons/icon-192.png', 192],
  ['icons/icon-512.png', 512],
  ['icons/icon-maskable-512.png', 512],
]

if (process.argv.includes('--check')) {
  const pngHeader = '89504e470d0a1a0a'
  for (const [file, size] of assets) {
    const png = await readFile(new URL(file, uiPublic))
    if (png.length < 24 || png.toString('hex', 0, 8) !== pngHeader ||
        png.toString('ascii', 12, 16) !== 'IHDR' ||
        png.readUInt32BE(16) !== size || png.readUInt32BE(20) !== size) {
      throw new Error(`${file}: expected a ${size}×${size} PNG`)
    }
  }
} else {
  const requireUi = createRequire(new URL('../ui/package.json', import.meta.url))
  const { Resvg } = requireUi('@resvg/resvg-js')
  const source = await readFile(new URL('icon-source.svg', uiPublic), 'utf8')
  await mkdir(new URL('icons/', uiPublic), { recursive: true })
  for (const [file, size] of assets) {
    const renderer = new Resvg(source, { fitTo: { mode: 'width', value: size } })
    await writeFile(new URL(file, uiPublic), renderer.render().asPng())
  }
}
