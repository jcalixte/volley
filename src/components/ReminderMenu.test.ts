import { flushPromises, mount } from "@vue/test-utils"
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest"
import ReminderMenu from "./ReminderMenu.vue"
import * as push from "@/lib/push"

vi.mock("@/lib/push", () => ({
  pushSupport: vi.fn(),
  pushKey: vi.fn(),
  followed: vi.fn(),
  follow: vi.fn(),
  unfollow: vi.fn(),
}))

const labels = { "2MB": "Nationale 2 Masculine · Poule B", PFA: "Pré-Nationale Féminine" }

async function menu(competitions: string[] = ["2MB"]) {
  const wrapper = mount(ReminderMenu, { props: { competitions, labels } })
  await flushPromises()
  return wrapper
}

function button(wrapper: Awaited<ReturnType<typeof menu>>, text: string) {
  const found = wrapper.findAll("button").find((b) => b.text().includes(text))
  if (!found) throw new Error(`no "${text}" button`)
  return found
}

beforeEach(() => {
  vi.mocked(push.pushSupport).mockReturnValue("supported")
  vi.mocked(push.pushKey).mockResolvedValue("AQID")
  vi.mocked(push.followed).mockResolvedValue(null)
  vi.mocked(push.follow).mockResolvedValue()
  vi.mocked(push.unfollow).mockResolvedValue()
  vi.stubGlobal("Notification", { permission: "default" })
})

afterEach(() => {
  vi.unstubAllGlobals()
  vi.clearAllMocks()
})

describe("ReminderMenu", () => {
  it("offers to turn reminders on for the picked teams", async () => {
    const wrapper = await menu(["2MB"])
    expect(wrapper.text()).toContain("Rappels de match")
    expect(wrapper.text()).toContain("La veille de chaque match à 11:00.")

    await button(wrapper, "Activer pour Nationale 2 Masculine · Poule B").trigger("click")
    await flushPromises()
    expect(push.follow).toHaveBeenCalledWith(["2MB"], "AQID")
    expect(wrapper.text()).toContain("Rappels activés")
  })

  it("offers to add the shown championships when they differ", async () => {
    vi.mocked(push.followed).mockResolvedValue(["2MB"])
    const wrapper = await menu(["2MB", "PFA"])
    expect(wrapper.text()).toContain("Rappels activés")
    expect(wrapper.text()).toContain(labels["2MB"])

    await button(wrapper, "Ajouter les championnats affichés").trigger("click")
    await flushPromises()
    expect(push.follow).toHaveBeenCalledWith(["2MB", "PFA"], "AQID")
  })

  it("adds nothing when the shown championships are the followed ones", async () => {
    vi.mocked(push.followed).mockResolvedValue(["2MB"])
    const wrapper = await menu(["2MB"])
    expect(wrapper.text()).not.toContain("Ajouter les championnats affichés")
  })

  it("adds nothing on top of the whole club", async () => {
    vi.mocked(push.followed).mockResolvedValue("club")
    const wrapper = await menu(["2MB"])
    expect(wrapper.text()).toContain("Toutes les équipes")
    expect(wrapper.text()).not.toContain("Ajouter les championnats affichés")
  })

  it("narrows the subscription on remove, and unfollows on the last one", async () => {
    vi.mocked(push.followed).mockResolvedValue(["2MB", "PFA"])
    const wrapper = await menu(["2MB"])

    await wrapper.get(`[aria-label="Retirer ${labels.PFA}"]`).trigger("click")
    await flushPromises()
    expect(push.follow).toHaveBeenCalledWith(["2MB"], "AQID")

    await wrapper.get(`[aria-label="Retirer ${labels["2MB"]}"]`).trigger("click")
    await flushPromises()
    expect(push.unfollow).toHaveBeenCalled()
    expect(wrapper.text()).toContain("Activer pour")
  })

  it("shows a short error instead of throwing", async () => {
    vi.mocked(push.follow).mockRejectedValue(Object.assign(new Error("429"), { status: 429 }))
    const wrapper = await menu(["2MB"])
    await button(wrapper, "Activer pour").trigger("click")
    await flushPromises()
    expect(wrapper.get('[role="alert"]').text()).toBe(
      "Trop de demandes, réessayez dans une minute.",
    )
    expect(wrapper.text()).toContain("Rappels de match")
  })

  // A disabled button drops focus, and the CSS dropdown closes over the error line.
  it("keeps the tapped button enabled while the request runs", async () => {
    let finish = () => {}
    vi.mocked(push.follow).mockReturnValue(new Promise<void>((resolve) => (finish = resolve)))
    const wrapper = await menu(["2MB"])
    const activate = button(wrapper, "Activer pour")

    await activate.trigger("click")
    expect(activate.attributes("disabled")).toBeUndefined()
    expect(activate.attributes("aria-disabled")).toBe("true")

    await activate.trigger("click")
    expect(push.follow).toHaveBeenCalledTimes(1)

    finish()
    await flushPromises()
  })

  it("asks iPhone users to add the site to the home screen", async () => {
    vi.mocked(push.pushSupport).mockReturnValue("ios-install")
    const wrapper = await menu()
    expect(wrapper.text()).toContain(
      "Sur iPhone, ajoutez d'abord le site à l'écran d'accueil (Partager → Sur l'écran d'accueil).",
    )
    expect(wrapper.text()).not.toContain("Activer pour")
  })

  it("explains blocked notifications", async () => {
    vi.stubGlobal("Notification", { permission: "denied" })
    const wrapper = await menu()
    expect(wrapper.text()).toContain(
      "Les notifications sont bloquées pour ce site dans les réglages du navigateur.",
    )
    expect(wrapper.text()).not.toContain("Activer pour")
  })

  it("renders nothing without push support", async () => {
    vi.mocked(push.pushSupport).mockReturnValue("unsupported")
    const wrapper = await menu()
    expect(wrapper.html()).toBe("<!--v-if-->")
  })

  it("renders nothing when the server has no push key", async () => {
    vi.mocked(push.pushKey).mockResolvedValue(null)
    const wrapper = await menu()
    expect(wrapper.text()).toBe("")
  })
})
