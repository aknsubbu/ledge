export type RequestOptions = {
  method?: string
  json?: unknown
  bearer?: string
  signal?: AbortSignal
}

// Every request carries X-Ledge and same-origin credentials (index §3.3 / §3.7).
export function request(path: string, opts: RequestOptions = {}): Promise<Response> {
  const headers: Record<string, string> = { 'X-Ledge': '1' }
  if (opts.bearer) headers.Authorization = `Bearer ${opts.bearer}`
  const hasBody = opts.json !== undefined
  if (hasBody) headers['Content-Type'] = 'application/json'
  return fetch(path, {
    method: opts.method ?? (hasBody ? 'POST' : 'GET'),
    headers,
    credentials: 'same-origin',
    body: hasBody ? JSON.stringify(opts.json) : undefined,
    signal: opts.signal,
  })
}
