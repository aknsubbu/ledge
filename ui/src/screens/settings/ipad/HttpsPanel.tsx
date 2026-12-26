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
  // Your own certificate comes first, and is set below. Without iPad access there is nothing to set up yet.
  if (ownPaths || (!lan.enabled && !lan.certificate)) return null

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
      const done = await act(on ? 'lan.https.enable' : 'lan.https.disable', {})
      // One press makes the certificate and opens AirDrop with it.
      if (on && done.ok) await act('lan.https.share', {})
    } finally {
      setBusy(false)
    }
  }

  const certificate = lan.certificate
  if (!certificate)
    return (
      <div className="row ipad-https">
        <p className="m">Encrypt what passes between this Mac and the iPad. Ledge makes the certificate and opens AirDrop for you.</p>
        <div className="ipad-actions">
          <button type="button" className="on" disabled={busy} onClick={() => void change(true)}>Turn on HTTPS</button>
        </div>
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
          In the AirDrop window, click your iPad. If it isn't there, unlock it, then on the iPad open Settings,
          General, AirDrop and pick <b>Everyone for 10 Minutes</b>.
          <button type="button" onClick={() => void act('lan.https.share', {})}>Open AirDrop again</button>
        </li>
        <li>
          Within 8 minutes, on the iPad open Settings, tap <b>Profile Downloaded</b>, then <b>Install</b>. It asks for
          your passcode and warns that the profile isn't signed. That is expected.
        </li>
        <li>
          Still in Settings, open General, About, <b>Certificate Trust Settings</b> and turn on{' '}
          <b>Ledge on {certificate.name.replace(/\.local$/i, '')}</b>.
        </li>
        <li>
          Click <b>Pair a device</b> above and scan the code with the iPad's camera. If Ledge is on your Home Screen,
          delete that icon and add it again.
        </li>
      </ol>
      <button type="button" disabled={busy} onClick={() => void change(false)}>Turn off HTTPS</button>
    </div>
  )
}
