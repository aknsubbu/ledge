// P4 must reproduce the Home Screen cookie behavior before enabling bearer credentials.
export const PWA_BEARER_FALLBACK: boolean = false

export function saveDeviceToken(_token: string): void {
  // Cookie-only pairing currently has no client-side token to persist.
}

export function installBearerFetch(_win?: Window): void {
  // Keep requests on their original cookie-only transport until the P4 decision.
}
