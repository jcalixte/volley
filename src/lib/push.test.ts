import { afterEach, describe, expect, it, vi } from "vitest"
import { READY_TIMEOUT_MS, base64UrlToBytes, follow, followed, pushSupport, unfollow } from "./push"

const IPHONE =
  "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"
const DESKTOP =
  "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36"

function browser(userAgent: string, { push = false, standalone = false } = {}) {
  const nav = {
    userAgent,
    platform: "",
    maxTouchPoints: 0,
    serviceWorker: {},
  } as unknown as Navigator
  const win = {
    ...(push ? { PushManager: class {}, Notification: class {} } : {}),
    matchMedia: (query: string) => ({ matches: standalone && query.includes("standalone") }),
  } as unknown as Window
  return [nav, win] as const
}

const subscription = {
  endpoint: "https://fcm.googleapis.com/fcm/send/abc",
  toJSON: () => ({
    endpoint: "https://fcm.googleapis.com/fcm/send/abc",
    keys: { p256dh: "BPUB", auth: "AUTH" },
  }),
  unsubscribe: vi.fn(async () => true),
}

function stubBrowser(existing: typeof subscription | null = null) {
  const pushManager = {
    getSubscription: vi.fn(async () => existing),
    subscribe: vi.fn(async () => subscription),
  }
  vi.stubGlobal("Notification", { permission: "default", requestPermission: async () => "granted" })
  Object.defineProperty(navigator, "serviceWorker", {
    configurable: true,
    value: { ready: Promise.resolve({ pushManager }) },
  })
  return pushManager
}

function stubFetch(answer: (url: string, init?: RequestInit) => Response) {
  const fetch = vi.fn(async (url: string, init?: RequestInit) => answer(url, init))
  vi.stubGlobal("fetch", fetch)
  return fetch
}

afterEach(() => {
  vi.useRealTimers()
  vi.unstubAllGlobals()
  Reflect.deleteProperty(navigator, "serviceWorker")
})

describe("base64UrlToBytes", () => {
  it("decodes base64url without padding", () => {
    expect([...base64UrlToBytes("AQID")]).toEqual([1, 2, 3])
    expect([...base64UrlToBytes("-_8")]).toEqual([251, 255])
  })
})

describe("pushSupport", () => {
  it("asks iPhone users to install the site first", () => {
    expect(pushSupport(...browser(IPHONE))).toBe("ios-install")
  })

  it("is supported wherever PushManager exists", () => {
    expect(pushSupport(...browser(IPHONE, { push: true }))).toBe("supported")
    expect(pushSupport(...browser(DESKTOP, { push: true }))).toBe("supported")
  })

  it("is unsupported on a desktop without PushManager", () => {
    expect(pushSupport(...browser(DESKTOP))).toBe("unsupported")
  })

  it("does not ask an installed iPhone app to install itself", () => {
    expect(pushSupport(...browser(IPHONE, { standalone: true }))).toBe("unsupported")
  })
})

describe("follow", () => {
  it("subscribes with the server key and posts the subscription", async () => {
    const pushManager = stubBrowser()
    const fetch = stubFetch(() => new Response(null, { status: 204 }))

    await follow(["2MB"], "AQID")

    expect(fetch).toHaveBeenCalledTimes(1)
    expect(pushManager.subscribe).toHaveBeenCalledWith({
      userVisibleOnly: true,
      applicationServerKey: new Uint8Array([1, 2, 3]),
    })
    const post = fetch.mock.calls.find(([url]) => url === "/api/push/subscription")
    expect(post?.[1]?.method).toBe("POST")
    expect(JSON.parse(post?.[1]?.body as string)).toEqual({
      endpoint: "https://fcm.googleapis.com/fcm/send/abc",
      keys: { p256dh: "BPUB", auth: "AUTH" },
      championships: ["2MB"],
    })
  })

  it("replaces a browser subscription made under an older server key", async () => {
    const pushManager = stubBrowser(subscription)
    pushManager.subscribe.mockRejectedValueOnce(new DOMException("other key", "InvalidStateError"))
    stubFetch(() => new Response(null, { status: 204 }))

    await follow(["2MB"], "AQID")

    expect(subscription.unsubscribe).toHaveBeenCalled()
    expect(pushManager.subscribe).toHaveBeenCalledTimes(2)
  })

  it("fails without subscribing when permission is not granted", async () => {
    const pushManager = stubBrowser()
    vi.stubGlobal("Notification", {
      permission: "default",
      requestPermission: async () => "default",
    })
    stubFetch(() => new Response(null, { status: 204 }))

    await expect(follow([], "AQID")).rejects.toThrow()
    expect(pushManager.subscribe).not.toHaveBeenCalled()
  })

  it("fails on a rate-limited answer", async () => {
    stubBrowser()
    stubFetch(() => new Response(null, { status: 429 }))

    await expect(follow([], "AQID")).rejects.toMatchObject({ status: 429 })
  })
})

describe("followed", () => {
  it("is null without a browser subscription", async () => {
    stubBrowser(null)
    const fetch = stubFetch(() => new Response(null, { status: 500 }))
    expect(await followed()).toBeNull()
    expect(fetch).not.toHaveBeenCalled()
  })

  it("is null when the backend does not know the device", async () => {
    stubBrowser(subscription)
    stubFetch(() => new Response(null, { status: 404 }))
    expect(await followed()).toBeNull()
  })

  it("reads championships, and an empty list as the whole club", async () => {
    stubBrowser(subscription)
    const fetch = stubFetch(() => Response.json({ championships: ["2MB"] }))
    expect(await followed()).toEqual(["2MB"])
    expect(fetch.mock.calls[0][0]).toBe(
      `/api/push/subscription?endpoint=${encodeURIComponent(subscription.endpoint)}`,
    )

    stubFetch(() => Response.json({ championships: [] }))
    expect(await followed()).toBe("club")
  })
})

describe("a service worker that never gets ready", () => {
  it("fails instead of hanging", async () => {
    vi.useFakeTimers()
    Object.defineProperty(navigator, "serviceWorker", {
      configurable: true,
      value: { ready: new Promise(() => {}) },
    })
    const fetch = stubFetch(() => new Response(null, { status: 204 }))

    const reading = followed()
    const assertion = expect(reading).rejects.toThrow("service worker not ready")
    await vi.advanceTimersByTimeAsync(READY_TIMEOUT_MS)
    await assertion
    expect(fetch).not.toHaveBeenCalled()
  })
})

describe("unfollow", () => {
  it("deletes on the backend, then unsubscribes the browser", async () => {
    stubBrowser(subscription)
    const fetch = stubFetch(() => new Response(null, { status: 204 }))
    await unfollow()
    expect(fetch.mock.calls[0][1]?.method).toBe("DELETE")
    expect(subscription.unsubscribe).toHaveBeenCalled()
  })
})
