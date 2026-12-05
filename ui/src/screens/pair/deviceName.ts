export function defaultDeviceName({ platform, maxTouchPoints }: { platform: string; maxTouchPoints: number }): string {
  if (platform === 'MacIntel' && maxTouchPoints > 1) return 'iPad'
  return platform || 'Device'
}
