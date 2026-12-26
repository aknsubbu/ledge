import { useState } from 'react'
import type { LanSlice } from '../../../contract'
import { useConfirm } from '../../../components/ConfirmDialog'
import { useNow } from '../../../components/approval/useNow'
import { act } from '../../../store/store'

// `new URL` lowercases the host, so the certificate's name is compared the same way.
const hostOf = (url: string) => new URL(url).hostname

/** HTTPS with the certificate Ledge makes: turning it on and off, and the steps the iPad needs. */
export function HttpsPanel({ lan, ownPaths }: { lan: LanSlice; ownPaths: boolean }) {
  const confirm = useConfirm()
  const now = useNow()
  const [busy, setBusy] = useState(false)
  // Your own certificate comes first, and is set below.
  if (ownPaths) return null

  async function change(on: boolean) {
    setBusy(true)
    try {
      if (lan.devices?.length) {
        const yes = await confirm({
          title: 'Paired iPads are signed out',
          body: `Pair them again once HTTPS is ${on ? 'on' : 'off'}.`,
          confirmLabel: on ? 'Turn on' : 'Turn off',
        })
        if (!yes) return
      }
      await act(on ? 'lan.https.enable' : 'lan.https.disable', {})
    } finally {
      setBusy(false)
    }
  }

  const certificate = lan.certificate
  if (!certificate)
    return (
      <div className="row ipad-https">
        <p className="m">Ledge can make a certificate for this Mac, so that what passes to the iPad is encrypted.</p>
        <button type="button" disabled={busy} onClick={() => void change(true)}>Turn on HTTPS</button>
      </div>
    )

  const until = new Date(certificate.expiresAt * 1000).toLocaleDateString(undefined, { dateStyle: 'medium' })
  const renamed = !!lan.urls?.length && !lan.urls.some((url) => hostOf(url) === certificate.name.toLowerCase())
  const problem = certificate.expiresAt <= now ? 'The certificate has expired.' : renamed ? 'This Mac has been renamed.' : null
  return (
    <div className="row ipad-https">
      <p className="m">HTTPS is on, with Ledge's certificate for {certificate.name}, until {until}.</p>
      {problem && <p className="ipad-tls-warning">{problem} Turn HTTPS off and on again.</p>}
      <ol className="ipad-https-steps">
        <li>
          <button type="button" onClick={() => void act('lan.https.share', {})}>AirDrop to iPad…</button>
        </li>
        <li>On the iPad, open Settings, tap <b>Profile Downloaded</b>, then <b>Install</b>.</li>
        <li>
          Still in Settings, open General, About, <b>Certificate Trust Settings</b> and turn on{' '}
          <b>Ledge on {certificate.name.replace(/\.local$/i, '')}</b>.
        </li>
        <li>Pair the iPad again.</li>
      </ol>
      <button type="button" disabled={busy} onClick={() => void change(false)}>Turn off HTTPS</button>
    </div>
  )
}
