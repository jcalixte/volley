export type PushSupport = "supported" | "ios-install" | "unsupported"

/** A failed reminder request: `status` is the HTTP status, or 0 when permission was refused. */
export class PushError extends Error {
  status: number

  constructor(status: number) {
    super(status ? `push API answered ${status}` : "notification permission refused")
    this.status = status
  }
}

const IOS = /iPhone|iPad|iPod/

// Safari on iOS exposes PushManager only to a site added to the home screen.
export function pushSupport(nav: Navigator = navigator, win: Window = window): PushSupport {
  if ("serviceWorker" in nav && "PushManager" in win && "Notification" in win) return "supported"
  const ios = IOS.test(nav.userAgent) || (nav.platform === "MacIntel" && nav.maxTouchPoints > 1)
  const standalone = win.matchMedia?.("(display-mode: standalone)").matches
  return ios && !standalone ? "ios-install" : "unsupported"
}

export function base64UrlToBytes(value: string): Uint8Array<ArrayBuffer> {
  const base64 = value.replace(/-/g, "+").replace(/_/g, "/")
  const binary = atob(base64.padEnd(Math.ceil(base64.length / 4) * 4, "="))
  return Uint8Array.from(binary, (char) => char.charCodeAt(0))
}

/** The server's VAPID public key; `null` when push is not configured there. */
export async function pushKey(): Promise<string | null> {
  const response = await fetch("/api/push/key")
  if (!response.ok) return null
  const { key } = (await response.json()) as { key: string }
  return key
}

/** How long to wait for the service worker before giving up. */
export const READY_TIMEOUT_MS = 10_000

// `ready` never settles when registration failed, as in Firefox private windows.
async function pushManager(): Promise<PushManager> {
  let timer: ReturnType<typeof setTimeout> | undefined
  const timeout = new Promise<never>((_, reject) => {
    timer = setTimeout(() => reject(new Error("service worker not ready")), READY_TIMEOUT_MS)
  })
  try {
    return (await Promise.race([navigator.serviceWorker.ready, timeout])).pushManager
  } finally {
    clearTimeout(timer)
  }
}

function subscriptionUrl(endpoint: string): string {
  return `/api/push/subscription?endpoint=${encodeURIComponent(endpoint)}`
}

/** What this device gets reminders for: championship keys, the whole club, or nothing. */
export async function followed(): Promise<string[] | "club" | null> {
  const subscription = await (await pushManager()).getSubscription()
  if (!subscription) return null
  const response = await fetch(subscriptionUrl(subscription.endpoint))
  if (response.status === 404) return null
  if (!response.ok) throw new PushError(response.status)
  const { championships } = (await response.json()) as { championships: string[] }
  return championships.length ? championships : "club"
}

/**
 * Replaces what this device follows; no championship means the whole club.
 * `key` is the one `pushKey()` returned, so a tap costs no extra rate-limited request.
 */
export async function follow(championships: string[], key: string): Promise<void> {
  if ((await Notification.requestPermission()) !== "granted") throw new PushError(0)
  const manager = await pushManager()
  const options = { userVisibleOnly: true, applicationServerKey: base64UrlToBytes(key) }
  let subscription: PushSubscription
  try {
    subscription = await manager.subscribe(options)
  } catch (cause) {
    // The browser still holds a subscription made under a previous server key.
    if (!(cause instanceof DOMException && cause.name === "InvalidStateError")) throw cause
    await (await manager.getSubscription())?.unsubscribe()
    subscription = await manager.subscribe(options)
  }
  const { endpoint, keys } = subscription.toJSON()
  const response = await fetch("/api/push/subscription", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({
      endpoint,
      keys: { p256dh: keys?.p256dh, auth: keys?.auth },
      championships,
    }),
  })
  if (!response.ok) throw new PushError(response.status)
}

export async function unfollow(): Promise<void> {
  const subscription = await (await pushManager()).getSubscription()
  if (!subscription) return
  const response = await fetch(subscriptionUrl(subscription.endpoint), { method: "DELETE" })
  if (!response.ok) throw new PushError(response.status)
  await subscription.unsubscribe()
}
