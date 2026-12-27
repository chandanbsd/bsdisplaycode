// Renders every section of slides.html to a PNG in the size App Store Connect asks for: the screenshots to
// ipad-13/NN-name.png, and a section with a data-size to banners/name.png.
//   node assets/app-store/render.mjs [name ...]
import { execFile } from 'node:child_process'
import { mkdtemp, mkdir, readFile, rm, writeFile } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { dirname, join } from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { promisify } from 'node:util'
import { crc32, deflateSync, inflateSync } from 'node:zlib'

const run = promisify(execFile)
const here = fileURLToPath(new URL('.', import.meta.url))
const chrome = process.env.CHROME_BIN ?? '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'

const page = await readFile(join(here, 'slides.html'), 'utf8')
const pictures = [...page.matchAll(/<section id="([^"]+)"(?: data-size="(\d+)x(\d+)")?/g)].map(([, name, width, height], index) => (width
  ? { name, file: join('banners', `${name}.png`), width: Number(width), height: Number(height) }
  : { name, file: join('ipad-13', `${String(index + 1).padStart(2, '0')}-${name}.png`), width: 2752, height: 2064 }))
const names = pictures.map((picture) => picture.name)
const asked = process.argv.slice(2)
const unknown = asked.filter((name) => !names.includes(name))
if (unknown.length) throw new Error(`No slide named ${unknown.join(', ')}. There are: ${names.join(', ')}`)

await Promise.all(pictures.map(async ({ name, file: path, width, height }) => {
  if (asked.length && !asked.includes(name)) return
  const file = join(here, path)
  await mkdir(dirname(file), { recursive: true })
  const profile = await mkdtemp(join(tmpdir(), 'slides-'))
  try {
    await run(chrome, [
      '--headless=new', '--hide-scrollbars', '--allow-file-access-from-files', '--force-device-scale-factor=1',
      '--force-color-profile=srgb', '--virtual-time-budget=4000', `--user-data-dir=${profile}`,
      `--window-size=${width},${height}`, `--screenshot=${file}`, `${pathToFileURL(join(here, 'slides.html'))}?slide=${name}`,
    ])
  } finally {
    await rm(profile, { recursive: true, force: true })
  }
  await writeFile(file, opaque(await readFile(file), width, height))
  console.log(file)
}))

/** The same picture without an alpha channel, which App Store Connect refuses. */
function opaque(png, width, height) {
  const chunks = []
  for (let at = 8; at < png.length;) {
    const size = png.readUInt32BE(at)
    chunks.push({ type: png.toString('latin1', at + 4, at + 8), data: png.subarray(at + 8, at + 8 + size) })
    at += size + 12
  }
  const header = Buffer.from(chunks.find((chunk) => chunk.type === 'IHDR').data)
  if (header.readUInt32BE(0) !== width || header.readUInt32BE(4) !== height) {
    throw new Error(`Rendered ${header.readUInt32BE(0)} × ${header.readUInt32BE(4)}, not ${width} × ${height}`)
  }
  const [depth, color] = [header[8], header[9]]
  if (depth !== 8 || ![2, 6].includes(color)) throw new Error(`Unexpected PNG: depth ${depth}, color type ${color}`)
  if (color === 2) return png

  const packed = inflateSync(Buffer.concat(chunks.filter((chunk) => chunk.type === 'IDAT').map((chunk) => chunk.data)))
  const [from, to] = [width * 4, width * 3]
  let above = Buffer.alloc(from)
  const rows = Buffer.alloc(height * (to + 1))
  for (let y = 0; y < height; y++) {
    const filter = packed[y * (from + 1)]
    const row = Buffer.from(packed.subarray(y * (from + 1) + 1, (y + 1) * (from + 1)))
    for (let x = 0; x < from; x++) {
      const [left, up, corner] = [x < 4 ? 0 : row[x - 4], above[x], x < 4 ? 0 : above[x - 4]]
      row[x] += filter === 1 ? left : filter === 2 ? up : filter === 3 ? (left + up) >> 1 : filter === 4 ? paeth(left, up, corner) : 0
    }
    // Written with the "up" filter, which suits flat colors.
    const start = y * (to + 1)
    rows[start] = 2
    for (let pixel = 0; pixel < width; pixel++) {
      for (let part = 0; part < 3; part++) rows[start + 1 + pixel * 3 + part] = row[pixel * 4 + part] - above[pixel * 4 + part]
    }
    above = row
  }
  header[9] = 2
  return Buffer.concat([
    png.subarray(0, 8), chunk('IHDR', header), chunk('sRGB', Buffer.from([0])), chunk('IDAT', deflateSync(rows, { level: 9 })),
    chunk('IEND', Buffer.alloc(0)),
  ])
}

function paeth(left, up, corner) {
  const guess = left + up - corner
  const [a, b, c] = [Math.abs(guess - left), Math.abs(guess - up), Math.abs(guess - corner)]
  return a <= b && a <= c ? left : b <= c ? up : corner
}

function chunk(type, data) {
  const body = Buffer.concat([Buffer.from(type, 'latin1'), data])
  const [size, sum] = [Buffer.alloc(4), Buffer.alloc(4)]
  size.writeUInt32BE(data.length)
  sum.writeUInt32BE(crc32(body))
  return Buffer.concat([size, body, sum])
}
