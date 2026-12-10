import { mkdir, readFile, writeFile } from 'node:fs/promises'
import { createRequire } from 'node:module'

const uiPublic = new URL('../ui/public/', import.meta.url)
// The square, opaque artwork every web icon is cut from. iPadOS and Android round the corners themselves.
const artwork = new URL('../Resources/AppIcon-ios.png', import.meta.url)
// [file, size in pixels, how much of the square the artwork fills]
// Android may crop a maskable icon to a circle, so its artwork is drawn a little smaller.
const assets = [
  ['apple-touch-icon.png', 180, 1],
  ['icons/icon-192.png', 192, 1],
  ['icons/icon-512.png', 512, 1],
  ['icons/icon-maskable-512.png', 512, 0.9],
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
  const href = `data:image/png;base64,${(await readFile(artwork)).toString('base64')}`
  await mkdir(new URL('icons/', uiPublic), { recursive: true })
  for (const [file, size, fill] of assets) {
    const inset = (1024 * (1 - fill)) / 2
    const source = `<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024">
      <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#1b243d"/><stop offset="1" stop-color="#0b1027"/></linearGradient>
      <rect width="1024" height="1024" fill="url(#bg)"/>
      <image href="${href}" x="${inset}" y="${inset}" width="${1024 * fill}" height="${1024 * fill}"/>
    </svg>`
    const renderer = new Resvg(source, { fitTo: { mode: 'width', value: size } })
    await writeFile(new URL(file, uiPublic), renderer.render().asPng())
  }
}
