import { inflateSync } from "node:zlib"

function inflateStreams(bytes) {
  const source = Buffer.from(bytes)
  const text = source.toString("latin1")
  const streams = []
  const pattern = /stream\r?\n([\s\S]*?)\r?\nendstream/g
  let match
  while ((match = pattern.exec(text))) {
    const raw = Buffer.from(match[1], "latin1")
    try {
      streams.push(inflateSync(raw).toString("utf8"))
    } catch {
      streams.push(raw.toString("latin1"))
    }
  }
  return streams.join("\n")
}

function decodeHex(hex, cmap) {
  const clean = hex.replace(/\s+/g, "")
  let output = ""
  for (let index = 0; index < clean.length; index += 4) {
    const code = clean.slice(index, index + 4).toUpperCase()
    output += cmap.get(code) || ""
  }
  return output
}

export function extractPdfText(bytes) {
  const inflated = inflateStreams(bytes)
  const cmap = new Map()
  const bfchar = /<([0-9A-Fa-f]+)>\s*<([0-9A-Fa-f]+)>/g
  let mapping
  while ((mapping = bfchar.exec(inflated))) {
    const source = mapping[1].toUpperCase().padStart(4, "0")
    const dest = mapping[2]
    let chars = ""
    for (let index = 0; index < dest.length; index += 4) {
      chars += String.fromCharCode(parseInt(dest.slice(index, index + 4), 16))
    }
    cmap.set(source, chars)
  }

  const lines = []
  const draws = /<([0-9A-Fa-f]+)>\s*Tj/g
  let draw
  while ((draw = draws.exec(inflated))) {
    lines.push(decodeHex(draw[1], cmap))
  }
  return lines.join("\n")
}
