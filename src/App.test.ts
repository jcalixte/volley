import { flushPromises, mount } from "@vue/test-utils"
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest"
import App from "./App.vue"
import type { Calendar, RawMatch } from "./lib/matches"
import type { Ranking, StandingRow, Standings } from "./lib/standings"

function match(overrides: Partial<RawMatch> = {}): RawMatch {
  return {
    code: "2MB004",
    poule: "2MB",
    competitionKey: "2MB",
    competition: "Nationale 2 Masculine · Poule B",
    ffvbUrl: "https://www.ffvbbeach.org/ffvbapp/resu/vbspo_calendrier.php?poule=2MB",
    entity: "ABCCS",
    round: "01",
    date: "2026-09-27",
    time: "16:00",
    team: "VIE AU GRAND AIR DE ST MAUR",
    opponent: "PARIS VOLLEY CLUB",
    opponentCode: "0751234",
    atHome: true,
    venue: "BROSSOLETTE",
    address: null,
    sets: "",
    score: "",
    referees: [],
    ...overrides,
  }
}

const calendar: Calendar = {
  club: "VIE AU GRAND AIR DE ST MAUR",
  season: "2026/2027",
  fetchedAt: Math.floor(Date.now() / 1000),
  stale: false,
  matches: [
    match(),
    match({ code: "2MB009", date: "2026-10-04", opponent: "PUC VOLLEY-BALL 3", atHome: false }),
    match({
      code: "1MAA012",
      poule: "1MAA",
      competitionKey: "1MA",
      competition: "Île-de-France Masculine · 1MA",
      entity: "LIIDF",
      date: "2026-10-11",
      opponent: "VOLLEY 6",
      sets: "3-1",
      score: "25-20,25-18,22-25,25-19",
    }),
    match({
      code: "1MAR040",
      poule: "1MAR",
      competitionKey: "1MA",
      competition: "Île-de-France Masculine · 1MA",
      entity: "LIIDF",
      date: "2027-02-06",
      opponent: "ASV",
    }),
  ],
}

function standing(overrides: Partial<StandingRow> = {}): StandingRow {
  return {
    rank: 1,
    team: "PUC VOLLEY-BALL 3",
    clubCode: "0757777",
    ours: false,
    points: 9,
    played: 3,
    won: 3,
    lost: 0,
    forfeits: 0,
    setsWon: 9,
    setsLost: 3,
    setRatio: "3.000",
    pointsWon: 290,
    pointsLost: 251,
    pointRatio: "1.155",
    ...overrides,
  }
}

function ranking(overrides: Partial<Ranking> = {}): Ranking {
  return {
    key: "2MB",
    title: "NATIONALE 2 MASCULINE - POULE B",
    level: "NAT",
    entity: "ABCCS",
    ffvbUrl: "https://www.ffvbbeach.org/ffvbapp/resu/vbspo_calendrier.php?poule=2MB",
    rows: [
      standing(),
      standing({ rank: 2, team: "VIE AU GRAND AIR DE ST MAUR", ours: true, points: 4 }),
    ],
    ...overrides,
  }
}

const standings: Standings = {
  season: "2026/2027",
  fetchedAt: Math.floor(Date.now() / 1000),
  stale: false,
  tables: [
    ranking(),
    ranking({
      key: "1MA",
      title: "CHAMPIONNAT REGIONAL 1 SENIOR MASCULIN : POULE A",
      level: "REG",
      entity: "LIIDF",
      rows: [standing({ team: "VIE AU GRAND AIR DE ST MAUR 2", ours: true, points: 6 })],
    }),
  ],
}

function stubFetch(body: Calendar, ok: boolean | number = true, tables: Standings = standings) {
  const status = typeof ok === "number" ? ok : ok ? 200 : 502
  vi.stubGlobal(
    "fetch",
    vi.fn((url: string) =>
      Promise.resolve({
        ok: status < 400,
        status,
        json: () => Promise.resolve(url.startsWith("/api/standings") ? tables : body),
      }),
    ),
  )
}

beforeEach(() => {
  vi.useFakeTimers()
  vi.setSystemTime(new Date(2026, 8, 4))
  localStorage.clear()
  history.replaceState(null, "", "/")
})

afterEach(() => {
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

async function render() {
  stubFetch(calendar)
  const wrapper = mount(App)
  await flushPromises()
  return wrapper
}

type Wrapper = Awaited<ReturnType<typeof render>>

function teamOptions(wrapper: Wrapper) {
  return wrapper.findAll(".dropdown-content label").map((o) => o.text())
}

async function pick(wrapper: Wrapper, key: string) {
  await wrapper.find(`input[type="checkbox"][value="${key}"]`).setValue(true)
}

async function pickRegional(wrapper: Wrapper) {
  await pick(wrapper, "1MA")
}

describe("App", () => {
  it("lists the upcoming matches of every team by default", async () => {
    const wrapper = await render()
    // The played 1MAA match is excluded from "À venir".
    expect(wrapper.findAll("section li")).toHaveLength(3)
    expect(wrapper.text()).toContain("PARIS VOLLEY CLUB")
    expect(wrapper.text()).toContain("ASV")
  })

  it("announces the next match at the top", async () => {
    const wrapper = await render()
    const header = wrapper.find("header")
    expect(header.text()).toContain("Prochain match")
    expect(header.text()).toContain("Dans 23 jours")
    expect(header.text()).toContain("Réception de")
    expect(wrapper.find('[data-testid="next-opponent"]').text()).toBe("PARIS VOLLEY CLUB")
  })

  it("follows the picked team in the header", async () => {
    const wrapper = await render()
    await pick(wrapper, "1MA")
    expect(wrapper.find('[data-testid="next-opponent"]').text()).toBe("ASV")
    expect(wrapper.find('[data-testid="last-result"]').text()).toContain("Victoire 3–1")
    expect(wrapper.find('[data-testid="last-result"]').text()).toContain("VOLLEY 6")
  })

  it("says so when the season has no match left", async () => {
    vi.setSystemTime(new Date(2027, 5, 1))
    const wrapper = await render()
    expect(wrapper.find('[data-testid="next-opponent"]').exists()).toBe(false)
    expect(wrapper.find("header").text()).toContain("Plus aucun match à venir")
  })

  it("marks home and away", async () => {
    const wrapper = await render()
    expect(wrapper.text()).toContain("Domicile")
    expect(wrapper.text()).toContain("Extérieur")
  })

  it("groups the aller and retour phases under one filter", async () => {
    const wrapper = await render()
    expect(teamOptions(wrapper).filter((f) => f.includes("Île-de-France"))).toHaveLength(1)
  })

  it("offers a Google subscription, the only route that works on Android", async () => {
    const wrapper = await render()
    const feed = encodeURIComponent(`${location.origin}/api/calendar.ics`)
    const links = wrapper.findAll("a").map((a) => a.attributes("href"))
    expect(links).toContain(`https://calendar.google.com/calendar/r?cid=${feed}`)
    expect(links).toContain(`webcal://${location.host}/api/calendar.ics`)
  })

  it("copies the feed address for clients that open neither scheme", async () => {
    const writeText = vi.fn(() => Promise.resolve())
    vi.stubGlobal("navigator", { ...navigator, clipboard: { writeText } })
    const wrapper = await render()
    const copy = wrapper.findAll("button").find((b) => b.text().includes("Copier le lien"))!
    await copy.trigger("click")
    await flushPromises()
    expect(writeText).toHaveBeenCalledWith(`${location.origin}/api/calendar.ics`)
    expect(wrapper.text()).toContain("Lien copié")
  })

  it("narrows the list to one championship when a filter is picked", async () => {
    const wrapper = await render()
    await pickRegional(wrapper)
    expect(wrapper.findAll("section li")).toHaveLength(1)
    expect(wrapper.text()).toContain("ASV")
    expect(wrapper.text()).not.toContain("PARIS VOLLEY CLUB")
  })

  it("shows several championships together", async () => {
    const wrapper = await render()
    await pick(wrapper, "2MB")
    await pickRegional(wrapper)
    expect(wrapper.findAll("section li")).toHaveLength(3)
    expect(wrapper.text()).toContain("PARIS VOLLEY CLUB")
    expect(wrapper.text()).toContain("ASV")
  })

  it("goes back to every team in one click", async () => {
    const wrapper = await render()
    await pickRegional(wrapper)
    const all = wrapper.findAll(".dropdown-content button")
    await all.find((b) => b.text() === "Toutes les équipes")!.trigger("click")
    expect(wrapper.findAll("section li")).toHaveLength(3)
    expect(new URL(location.href).searchParams.has("equipe")).toBe(false)
  })

  it("closes the team picker on an outside tap or a second tap on the trigger", async () => {
    const wrapper = await render()
    const trigger = wrapper.find('[data-testid="team-picker"]')
    const picker = () => trigger.element.parentElement!.classList
    await trigger.trigger("click")
    expect(picker()).toContain("dropdown-open")
    await pickRegional(wrapper)
    expect(picker()).toContain("dropdown-open")
    document.body.dispatchEvent(new Event("pointerdown", { bubbles: true }))
    await flushPromises()
    expect(picker()).not.toContain("dropdown-open")
    await trigger.trigger("click")
    await trigger.trigger("click")
    expect(picker()).not.toContain("dropdown-open")
  })

  it("shows played matches with their score under Résultats", async () => {
    const wrapper = await render()
    const results = wrapper.findAll("button").find((b) => b.text().startsWith("Résultats"))!
    await results.trigger("click")
    expect(wrapper.findAll("section li")).toHaveLength(1)
    expect(wrapper.text()).toContain("3–1")
    expect(wrapper.text()).toContain("25-20 · 25-18 · 22-25 · 25-19")
  })

  it("sums the season record above the results", async () => {
    stubFetch({
      ...calendar,
      matches: [
        ...calendar.matches,
        match({
          code: "2MB013",
          date: "2026-10-18",
          sets: "1-3",
          score: "20-25,25-22,18-25,21-25",
        }),
      ],
    })
    const wrapper = mount(App)
    await flushPromises()
    const results = wrapper.findAll("button").find((b) => b.text().startsWith("Résultats"))!
    await results.trigger("click")
    const record = wrapper
      .find('[data-testid="season-record"]')
      .findAll("dd")
      .map((d) => d.text())
    expect(record).toEqual(["1", "1", "4–4"])
  })

  it("counts only the results of the picked championship", async () => {
    const wrapper = await render()
    const tab = () => wrapper.findAll("button").find((b) => b.text().startsWith("Résultats"))!
    expect(tab().text()).toBe("Résultats (1)")
    await pick(wrapper, "2MB")
    expect(tab().text()).toBe("Résultats (0)")
  })

  it("warns when the calendar being shown is a stale fallback", async () => {
    stubFetch({ ...calendar, stale: true })
    const wrapper = mount(App)
    await flushPromises()
    expect(wrapper.text()).toContain("La FFVB ne répond pas")
  })

  it("surfaces an error instead of an empty page when the API is down", async () => {
    stubFetch(calendar, false)
    const wrapper = mount(App)
    await flushPromises()
    expect(wrapper.text()).toContain("injoignable")
  })

  it("says FFVB is in maintenance when the API answers 503", async () => {
    stubFetch(calendar, 503)
    const wrapper = mount(App)
    await flushPromises()
    expect(wrapper.text()).toContain("en maintenance")
  })
})

describe("remembering a team", () => {
  it("keeps the picked championship for the next visit", async () => {
    const first = await render()
    await pickRegional(first)

    const second = await render()
    expect(second.findAll("section li")).toHaveLength(1)
    expect(second.text()).toContain("ASV")
  })

  it("puts the championship in the URL so a link can be shared", async () => {
    const wrapper = await render()
    await pickRegional(wrapper)
    expect(new URL(location.href).searchParams.get("equipe")).toBe("1MA")
  })

  it("puts every picked championship in the URL", async () => {
    const wrapper = await render()
    await pick(wrapper, "2MB")
    await pickRegional(wrapper)
    expect(new URL(location.href).searchParams.get("equipe")).toBe("2MB,1MA")
  })

  it("opens on the championships named in the link", async () => {
    history.replaceState(null, "", "/?equipe=2MB,1MA")
    const wrapper = await render()
    expect(wrapper.findAll("section li")).toHaveLength(3)
  })

  it("opens on the championship named in the link", async () => {
    history.replaceState(null, "", "/?equipe=1MA")
    const wrapper = await render()
    expect(wrapper.findAll("section li")).toHaveLength(1)
    expect(wrapper.text()).toContain("ASV")
  })

  it("falls back to every team when the remembered championship is gone", async () => {
    localStorage.setItem("equipe", "9XX")
    const wrapper = await render()
    expect(wrapper.findAll("section li")).toHaveLength(3)
  })
})

describe("adding to a calendar", () => {
  it("offers a subscription for the whole club by default", async () => {
    const wrapper = await render()
    const subscribe = wrapper.find('a[href^="webcal://"]')
    expect(subscribe.exists()).toBe(true)
    expect(subscribe.attributes("href")).not.toContain("equipe=")
  })

  it("scopes the subscription to the picked championship", async () => {
    const wrapper = await render()
    await pickRegional(wrapper)
    expect(wrapper.find('a[href^="webcal://"]').attributes("href")).toContain("equipe=1MA")
  })

  it("names the championship being subscribed to", async () => {
    const wrapper = await render()
    await pickRegional(wrapper)
    expect(wrapper.find(".menu-title").text()).toBe("Île-de-France Masculine · 1MA")
  })

  it("puts several championships in one subscription", async () => {
    const wrapper = await render()
    await pick(wrapper, "2MB")
    await pickRegional(wrapper)
    expect(wrapper.find('a[href^="webcal://"]').attributes("href")).toContain("equipe=2MB,1MA")
    expect(wrapper.find(".menu-title").text()).toBe(
      "Nationale 2 Masculine · Poule B + Île-de-France Masculine · 1MA",
    )
  })

  it("also offers a one-off download", async () => {
    const wrapper = await render()
    const download = wrapper.find("a[download]")
    expect(download.exists()).toBe(true)
    expect(download.attributes("href")).toContain("/api/calendar.ics")
  })
})

describe("the calendar view", () => {
  async function openCalendar(wrapper: Wrapper) {
    const tab = wrapper.findAll("button").find((b) => b.text() === "Calendrier")!
    await tab.trigger("click")
    return wrapper
  }

  it("opens on the current month with today highlighted", async () => {
    const wrapper = await openCalendar(await render())
    expect(wrapper.text()).toContain("septembre 2026")
    const today = wrapper.findAll(".bg-primary.rounded-full")
    expect(today).toHaveLength(1)
    expect(today[0].text()).toBe("4")
  })

  it("places a match on its own day and leaves the other months out", async () => {
    const wrapper = await openCalendar(await render())
    const chip = wrapper.find('[title*="PARIS VOLLEY CLUB"]')
    expect(chip.text()).toContain("16:00")
    expect(wrapper.text()).not.toContain("ASV")
  })

  it("walks to the month that holds the next match", async () => {
    const wrapper = await openCalendar(await render())
    await wrapper.find('[aria-label="Mois suivant"]').trigger("click")
    expect(wrapper.text()).toContain("octobre 2026")
    expect(wrapper.text()).toContain("PUC VOLLEY-BALL 3")
    expect(wrapper.text()).toContain("3–1")
  })

  it("offers a way back once the month on show is not the current one", async () => {
    const wrapper = await openCalendar(await render())
    expect(wrapper.text()).not.toContain("Aujourd'hui")
    await wrapper.find('[aria-label="Mois précédent"]').trigger("click")
    const back = wrapper.findAll("button").find((b) => b.text() === "Aujourd'hui")!
    await back.trigger("click")
    expect(wrapper.text()).toContain("septembre 2026")
  })

  it("gives each championship its own colour", async () => {
    const wrapper = await openCalendar(await render())
    await wrapper.find('[aria-label="Mois suivant"]').trigger("click")
    const chip = (opponent: string) =>
      wrapper.findAll("[title]").find((c) => c.attributes("title")!.includes(opponent))!
    const national = chip("PUC VOLLEY-BALL 3").attributes("style")
    const regional = chip("VOLLEY 6").attributes("style")
    expect(national).toContain("--team:")
    expect(regional).toContain("--team:")
    expect(national).not.toBe(regional)
  })

  it("names each colour in a legend", async () => {
    const calendarView = (await openCalendar(await render())).find("section")
    expect(calendarView.text()).toContain("Nationale 2 Masculine · Poule B")
    expect(calendarView.text()).toContain("Île-de-France Masculine · 1MA")
  })

  it("keeps the team filter", async () => {
    const wrapper = await render()
    await pickRegional(wrapper)
    await openCalendar(wrapper)
    await wrapper.find('[aria-label="Mois suivant"]').trigger("click")
    expect(wrapper.text()).toContain("VOLLEY 6")
    expect(wrapper.text()).not.toContain("PUC VOLLEY-BALL 3")
  })
})

describe("the ranking view", () => {
  async function openRanking(wrapper: Wrapper) {
    const tab = wrapper.findAll("button").find((b) => b.text() === "Classement")!
    await tab.trigger("click")
    await flushPromises()
    return wrapper
  }

  it("leaves the ranking unfetched until the tab is opened", async () => {
    const wrapper = await render()
    expect(vi.mocked(fetch).mock.calls.map(([url]) => url)).not.toContain("/api/standings")
    await openRanking(wrapper)
    expect(vi.mocked(fetch).mock.calls.map(([url]) => url)).toContain("/api/standings")
  })

  it("shows every championship's table when no team is picked", async () => {
    const wrapper = await openRanking(await render())
    expect(wrapper.findAll("table")).toHaveLength(2)
    expect(wrapper.text()).toContain("PUC VOLLEY-BALL 3")
  })

  it("names the table with the app's own wording, not FFVB's capitals", async () => {
    const wrapper = await openRanking(await render())
    expect(wrapper.text()).toContain("Nationale 2 Masculine · Poule B")
    expect(wrapper.text()).not.toContain("NATIONALE 2 MASCULINE")
  })

  it("narrows to the table of the picked championship", async () => {
    const wrapper = await render()
    await pickRegional(wrapper)
    await openRanking(wrapper)
    expect(wrapper.findAll("table")).toHaveLength(1)
    expect(wrapper.text()).toContain("VIE AU GRAND AIR DE ST MAUR 2")
  })

  it("highlights our own line", async () => {
    const wrapper = await openRanking(await render())
    const ours = wrapper.findAll("tbody tr").filter((row) => row.classes("bg-primary/10"))
    expect(ours).toHaveLength(2)
  })

  it("puts our position above each table, in the championship's colour", async () => {
    const wrapper = await openRanking(await render())
    const cards = wrapper.findAll('[data-testid="our-rank"]')
    expect(cards.map((card) => card.find("p").text())).toEqual(["2e", "1er"])
    expect(cards[0].text()).toContain("sur 2")
    expect(cards[0].attributes("style")).toContain("background-color")
  })

  it("says so when the championship has no published table", async () => {
    const wrapper = await render()
    await pick(wrapper, "2MB")
    stubFetch(calendar, true, { ...standings, tables: [] })
    await openRanking(wrapper)
    expect(wrapper.text()).toContain("ne publie pas de classement")
  })

  it("surfaces an error instead of an empty table when the ranking is down", async () => {
    stubFetch(calendar)
    const wrapper = mount(App)
    await flushPromises()
    stubFetch(calendar, false)
    await openRanking(wrapper)
    expect(wrapper.text()).toContain("injoignable")
  })
})

describe("the summary view", () => {
  async function openSummary(wrapper: Wrapper) {
    const tab = wrapper.findAll("button").find((b) => b.text() === "Synthèse")!
    await tab.trigger("click")
    await flushPromises()
    return wrapper
  }

  it("lays the season out as dates down and one column per team", async () => {
    const wrapper = await openSummary(await render())
    const headers = wrapper.findAll('[data-testid="summary-grid"] th').map((th) => th.text())
    expect(headers).toEqual([
      "Date",
      "Heure",
      "Nationale 2 Masculine · Poule B",
      "Heure",
      "Île-de-France Masculine · 1MA",
    ])
    const rows = wrapper.findAll('[data-testid="summary-row"]')
    expect(rows).toHaveLength(4)
    const cells = rows[2].findAll("td").map((td) => td.text())
    expect(cells[0]).toContain("11/10")
    expect(cells[1]).toBe("")
    expect(cells[2]).toBe("")
    expect(cells[3]).toBe("16:00")
    expect(cells[4]).toContain("VOLLEY 6")
    expect(cells[4]).toContain("3–1")
  })

  it("puts teams playing the same day on one row, each with its own time", async () => {
    stubFetch({
      ...calendar,
      matches: [
        ...calendar.matches,
        match({
          code: "1MAA001",
          poule: "1MAA",
          competitionKey: "1MA",
          competition: "Île-de-France Masculine · 1MA",
          date: "2026-09-27",
          time: "14:00",
          opponent: "RAMBOUILLET",
        }),
      ],
    })
    const wrapper = mount(App)
    await flushPromises()
    await openSummary(wrapper)
    const first = wrapper.findAll('[data-testid="summary-row"]')[0].findAll("td")
    expect(first[1].text()).toBe("14:00")
    expect(first[2].text()).toContain("RAMBOUILLET")
    expect(first[3].text()).toBe("16:00")
    expect(first[4].text()).toContain("PARIS VOLLEY CLUB")
  })

  it("opens each month with a divider row", async () => {
    const wrapper = await openSummary(await render())
    const months = wrapper.findAll('[data-testid="summary-month"]').map((tr) => tr.text())
    expect(months).toEqual(["septembre 2026", "octobre 2026", "février 2027"])
  })

  it("keeps to the picked teams", async () => {
    const wrapper = await render()
    await pickRegional(wrapper)
    await openSummary(wrapper)
    const headers = wrapper.findAll('[data-testid="summary-grid"] th').map((th) => th.text())
    expect(headers).toEqual(["Date", "Heure", "Île-de-France Masculine · 1MA"])
    expect(wrapper.findAll('[data-testid="summary-row"]')).toHaveLength(2)
  })

  it("stays light whatever the screen's theme", async () => {
    const wrapper = await openSummary(await render())
    expect(wrapper.find('article[data-theme="light"]').exists()).toBe(true)
  })

  it("opens the print dialog", async () => {
    const print = vi.fn()
    vi.stubGlobal("print", print)
    const wrapper = await openSummary(await render())
    await wrapper
      .findAll("button")
      .find((b) => b.text() === "Imprimer")!
      .trigger("click")
    expect(print).toHaveBeenCalled()
  })
})

describe("the open tab", () => {
  async function openTab(wrapper: Wrapper, label: string) {
    const tab = wrapper.findAll("button").find((b) => b.text().startsWith(label))!
    await tab.trigger("click")
    await flushPromises()
    return wrapper
  }

  it("puts the tab in the URL so a link opens on it", async () => {
    await openTab(await render(), "Calendrier")
    expect(new URL(location.href).searchParams.get("onglet")).toBe("calendar")
  })

  it("keeps the URL clean on the default tab", async () => {
    const wrapper = await openTab(await render(), "Calendrier")
    await openTab(wrapper, "À venir")
    expect(new URL(location.href).searchParams.has("onglet")).toBe(false)
  })

  it("opens on the tab named in the link", async () => {
    history.replaceState(null, "", "/?onglet=calendar")
    const wrapper = await render()
    expect(wrapper.text()).toContain("septembre 2026")
  })

  it("stays on the tab after a reload", async () => {
    await openTab(await render(), "Résultats")
    history.replaceState(null, "", "/")

    const second = await render()
    expect(second.findAll("section li")).toHaveLength(1)
    expect(second.text()).toContain("VOLLEY 6")
  })

  it("fetches the ranking when the link opens on it", async () => {
    history.replaceState(null, "", "/?onglet=standings")
    const wrapper = await render()
    expect(wrapper.findAll("table").length).toBeGreaterThan(0)
  })

  it("ignores a tab name that no longer exists", async () => {
    history.replaceState(null, "", "/?onglet=inconnu")
    const wrapper = await render()
    expect(wrapper.findAll("section li")).toHaveLength(3)
  })
})

describe("another club's agenda", () => {
  it("links each opponent to its own agenda", async () => {
    const wrapper = await render()
    const link = wrapper.find('a[href="/?club=0751234"]')
    expect(link.exists()).toBe(true)
    expect(link.text()).toBe("PARIS VOLLEY CLUB")
  })

  it("gives a bye no link", async () => {
    stubFetch({ ...calendar, matches: [match({ opponent: "EXEMPT", opponentCode: "" })] })
    const wrapper = mount(App)
    await flushPromises()
    expect(wrapper.find('[data-testid="next-opponent"] a').exists()).toBe(false)
    expect(wrapper.find('[data-testid="next-opponent"]').text()).toBe("EXEMPT")
  })

  it("links each team of the ranking to its agenda", async () => {
    history.replaceState(null, "", "/?onglet=standings")
    const wrapper = await render()
    expect(wrapper.find('a[href="/?club=0757777"]').text()).toBe("PUC VOLLEY-BALL 3")
  })

  describe("opened from a club link", () => {
    const epinal: Calendar = {
      ...calendar,
      club: "EPINAL GOLBEY VOLLEY-BALL (EGVB)",
      matches: [
        match({
          team: "EPINAL GOLBEY VOLLEY-BALL (EGVB)",
          opponent: "VIE AU GRAND AIR DE ST MAUR",
          opponentCode: "0941410",
        }),
      ],
    }

    async function visitEpinal() {
      history.replaceState(null, "", "/?club=0885362")
      stubFetch(epinal)
      const wrapper = mount(App)
      await flushPromises()
      return wrapper
    }

    it("fetches that club's calendar", async () => {
      await visitEpinal()
      expect(fetch).toHaveBeenCalledWith("/api/matches?club=0885362")
    })

    it("fetches that club's ranking", async () => {
      history.replaceState(null, "", "/?club=0885362&onglet=standings")
      stubFetch(epinal)
      mount(App)
      await flushPromises()
      expect(fetch).toHaveBeenCalledWith("/api/standings?club=0885362")
    })

    it("names the club and offers a way back to ours", async () => {
      const wrapper = await visitEpinal()
      expect(wrapper.find("h1").text()).toBe("EPINAL GOLBEY VOLLEY-BALL (EGVB)")
      expect(wrapper.find('[data-testid="home-club-link"]').attributes("href")).toBe("/")
    })

    it("links our club back to the plain page", async () => {
      const wrapper = await visitEpinal()
      expect(wrapper.find('[data-testid="next-opponent"] a').attributes("href")).toBe("/")
    })

    it("offers no subscription, which only covers our club", async () => {
      const wrapper = await visitEpinal()
      expect(wrapper.text()).not.toContain("Ajouter à mon agenda")
    })

    it("leaves our remembered team picks alone", async () => {
      localStorage.setItem("equipe", "2MB")
      history.replaceState(null, "", "/?club=0885362&equipe=1MA")
      stubFetch(epinal)
      const wrapper = mount(App)
      await flushPromises()
      await wrapper.find('input[type="checkbox"]').trigger("change")
      await flushPromises()
      expect(location.search).toContain("equipe=2MB")
      expect(localStorage.getItem("equipe")).toBe("2MB")
    })
  })
})
