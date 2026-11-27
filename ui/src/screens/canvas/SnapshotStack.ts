// Bounded undo history: the oldest snapshot is dropped once `max` is exceeded.
export class SnapshotStack<T> {
  private readonly items: T[] = []
  private readonly max: number

  constructor(max = 20) {
    this.max = max
  }

  push(t: T): void {
    this.items.push(t)
    if (this.items.length > this.max) this.items.shift()
  }

  pop(): T | undefined {
    return this.items.pop()
  }

  get size(): number {
    return this.items.length
  }
}
