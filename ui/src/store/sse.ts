export type SseHandlers = {
  // Called for every chunk read, including comment-only pings (the liveness signal).
  onChunk: () => void
  onSlice: (name: string, slice: unknown) => void
}

// Parses text/event-stream by hand: EventSource hides ": ping" comments.
export async function readSse(body: ReadableStream<Uint8Array>, h: SseHandlers): Promise<void> {
  const reader = body.getReader()
  const decoder = new TextDecoder()
  let buf = ''
  for (;;) {
    const { value, done } = await reader.read()
    if (done) return
    h.onChunk()
    buf += decoder.decode(value, { stream: true })
    let end = buf.indexOf('\n\n')
    while (end !== -1) {
      const block = buf.slice(0, end)
      buf = buf.slice(end + 2)
      let event = 'message'
      const data: string[] = []
      for (const line of block.split('\n')) {
        if (line === '' || line.startsWith(':')) continue
        const colon = line.indexOf(':')
        const field = line.slice(0, colon)
        const val = line.slice(colon + 1).replace(/^ /, '')
        if (field === 'event') event = val
        else if (field === 'data') data.push(val)
      }
      if (event === 'slice' && data.length > 0) {
        const msg = JSON.parse(data.join('\n')) as { name: string; slice: unknown }
        h.onSlice(msg.name, msg.slice)
      }
      end = buf.indexOf('\n\n')
    }
  }
}
