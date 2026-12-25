type Cell = { kind: 'same' | 'removed' | 'added' | 'empty'; text: string }

const lines = (text: string) => text === '' ? [] : text.split('\n')
const matches = (a: string, b: string) => a === b && !a.includes('\uFFFD')

export function diffRows(before: string, after: string, write: boolean): Cell[][] {
  const right = lines(after)
  if (write) return right.map((text) => [{ kind: 'added', text }])

  const left = lines(before)
  // Each entry counts the common subsequence remaining from this pair of lines.
  const lcs = Array.from({ length: left.length + 1 }, () => new Uint32Array(right.length + 1))
  for (let i = left.length - 1; i >= 0; i--) {
    for (let j = right.length - 1; j >= 0; j--) {
      lcs[i][j] = matches(left[i], right[j])
        ? 1 + lcs[i + 1][j + 1]
        : Math.max(lcs[i + 1][j], lcs[i][j + 1])
    }
  }

  const rows: Cell[][] = []
  const empty: Cell = { kind: 'empty', text: '' }
  let i = 0
  let j = 0
  while (i < left.length || j < right.length) {
    let removed = i
    let added = j
    // Pair all edits up to the next unchanged line, regardless of traversal order.
    while (i < left.length && j < right.length && !matches(left[i], right[j])) {
      if (lcs[i + 1][j] >= lcs[i][j + 1]) i++
      else j++
    }
    if (i === left.length || j === right.length) {
      i = left.length
      j = right.length
    }
    while (removed < i || added < j) {
      rows.push([
        removed < i ? { kind: 'removed', text: left[removed++] } : empty,
        added < j ? { kind: 'added', text: right[added++] } : empty,
      ])
    }
    if (i < left.length && j < right.length) {
      rows.push([{ kind: 'same', text: left[i++] }, { kind: 'same', text: right[j++] }])
    }
  }
  return rows
}
