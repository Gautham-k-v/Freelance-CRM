import { render, screen, waitFor } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { MemoryRouter } from "react-router-dom"
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest"
import App from "../App.jsx"
import PublicProjectTrackPage from "../pages/PublicProjectTrackPage.jsx"
import { readFileSync } from "node:fs"
import { resolve } from "node:path"

const TOKEN_A = "C".repeat(43)
const TOKEN_B = "D".repeat(43)
const readPublicProjectTracking = vi.fn()

vi.mock("../lib/publicProjectTrackingApi.js", async () => {
  const actual = await vi.importActual("../lib/publicProjectTrackingApi.js")
  return {
    ...actual,
    readPublicProjectTracking: (...args) => readPublicProjectTracking(...args),
  }
})

vi.mock("../lib/supabase.js", () => ({
  supabase: null,
  getSupabaseConfigError: () => "Supabase is not configured.",
}))

const projectionA = {
  public_title: "Public rebuild A",
  public_status: "in_progress",
  progress: null,
  deadline: null,
  milestones: [{ public_title: "Approved milestone", status: "pending" }],
  updates: [{ public_body: "<b>Approved update</b>", created_at: "2026-12-27T01:00:00Z" }],
  last_public_update_at: "2026-12-27T01:00:00Z",
}

const projectionB = {
  ...projectionA,
  public_title: "Public rebuild B",
}

function setLocation({ hash = "", search = "" } = {}) {
  window.history.replaceState(null, "", `/track${search}${hash}`)
}

describe("standalone public tracking page", () => {
  beforeEach(() => {
    readPublicProjectTracking.mockReset()
    setLocation({ hash: `#${TOKEN_A}` })
    localStorage.clear()
    sessionStorage.clear()
  })

  afterEach(() => {
    document.title = "Freelance CRM"
  })

  it("registers the public route outside authentication guards", () => {
    const source = readFileSync(resolve(import.meta.dirname, "../App.jsx"), "utf8")
    expect(source).toContain('<Route path="/track" element={<PublicProjectTrackPage />} />')
    expect(source.indexOf('path="/track"')).toBeLessThan(source.indexOf("<RequireAuth"))
    const main = readFileSync(resolve(import.meta.dirname, "../main.jsx"), "utf8")
    expect(main).toContain("trackingEntry")
    expect(main).toContain("isPublicTrackingPath")
    expect(main).not.toMatch(/from ["']\.\/App\.jsx["']/)
    expect(main).not.toMatch(/from ["']\.\/context\/AuthContext\.jsx["']/)
    expect(main).not.toMatch(/from ["']\.\/lib\/supabase\.js["']/)
    expect(main).toContain('import("./App.jsx")')
    expect(main).toContain('import("./context/AuthContext.jsx")')
    expect(main).toContain('import("./lib/supabase.js")')
    const html = readFileSync(resolve(import.meta.dirname, "../../index.html"), "utf8")
    expect(html).toContain('name="referrer" content="no-referrer"')
    expect(html).not.toContain("fonts.googleapis.com")
  })

  it("loads a valid public projection without requiring authentication", async () => {
    readPublicProjectTracking.mockResolvedValue({ ok: true, kind: "ready", projection: projectionA })
    render(
      <MemoryRouter>
        <PublicProjectTrackPage />
      </MemoryRouter>,
    )
    expect(await screen.findByText("Public rebuild A")).toBeInTheDocument()
    expect(screen.getByText("Unknown")).toBeInTheDocument()
    expect(screen.getByText("Not shown")).toBeInTheDocument()
    expect(screen.getByText("Approved milestone")).toBeInTheDocument()
    expect(screen.getByText("<b>Approved update</b>")).toBeInTheDocument()
    expect(document.querySelector("b")).toBeNull()
    expect(screen.queryByText("Sign in")).not.toBeInTheDocument()
    expect(document.title).toBe("Project tracking · Freelance CRM")
    expect(document.title).not.toContain(TOKEN_A)
    expect(document.querySelector('meta[name="robots"]')?.getAttribute("content")).toBe("noindex, nofollow")
    expect(localStorage.getItem(TOKEN_A)).toBeNull()
    expect(sessionStorage.getItem(TOKEN_A)).toBeNull()
    expect(JSON.stringify(localStorage)).not.toContain(TOKEN_A)
    expect(JSON.stringify(sessionStorage)).not.toContain(TOKEN_A)
  })

  it("shows the same generic unavailable state for missing, malformed, and query tokens", async () => {
    setLocation({ hash: "" })
    const missing = render(<PublicProjectTrackPage />)
    expect(await screen.findByText("This tracking link is unavailable.")).toBeInTheDocument()
    expect(readPublicProjectTracking).not.toHaveBeenCalled()
    missing.unmount()

    setLocation({ hash: "#short" })
    const malformed = render(<PublicProjectTrackPage />)
    expect(await screen.findByText("This tracking link is unavailable.")).toBeInTheDocument()
    malformed.unmount()

    setLocation({ hash: `#${TOKEN_A}`, search: `?token=${TOKEN_A}` })
    render(<PublicProjectTrackPage />)
    expect(await screen.findByText("This tracking link is unavailable.")).toBeInTheDocument()
    expect(readPublicProjectTracking).not.toHaveBeenCalled()
  })

  it("shows rate-limit, network, and retry states", async () => {
    const user = userEvent.setup()
    readPublicProjectTracking.mockResolvedValueOnce({
      ok: false,
      kind: "rate_limited",
      retry: false,
      message: "Too many tracking requests. Try again later.",
    })
    const limited = render(<PublicProjectTrackPage />)
    expect(await screen.findByText("Too many tracking requests. Try again later.")).toBeInTheDocument()
    expect(screen.queryByRole("button", { name: "Retry" })).not.toBeInTheDocument()
    limited.unmount()

    readPublicProjectTracking
      .mockResolvedValueOnce({
        ok: false,
        kind: "network",
        retry: true,
        message: "The tracking page could not reach the server.",
      })
      .mockResolvedValueOnce({ ok: true, kind: "ready", projection: projectionA })
    render(<PublicProjectTrackPage />)
    expect(await screen.findByText("The tracking page could not reach the server.")).toBeInTheDocument()
    await user.click(screen.getByRole("button", { name: "Retry" }))
    expect(await screen.findByText("Public rebuild A")).toBeInTheDocument()
  })

  it("clears the previous projection when the fragment token changes", async () => {
    readPublicProjectTracking
      .mockResolvedValueOnce({ ok: true, kind: "ready", projection: projectionA })
      .mockResolvedValueOnce({ ok: true, kind: "ready", projection: projectionB })
    render(<PublicProjectTrackPage />)
    expect(await screen.findByText("Public rebuild A")).toBeInTheDocument()
    setLocation({ hash: `#${TOKEN_B}` })
    window.dispatchEvent(new Event("hashchange"))
    await waitFor(() => {
      expect(screen.queryByText("Public rebuild A")).not.toBeInTheDocument()
    })
    expect(await screen.findByText("Public rebuild B")).toBeInTheDocument()
  })

  it("ignores a late response after the token changes", async () => {
    let resolveA
    readPublicProjectTracking
      .mockReturnValueOnce(new Promise((resolve) => {
        resolveA = resolve
      }))
      .mockResolvedValueOnce({ ok: true, kind: "ready", projection: projectionB })
    render(<PublicProjectTrackPage />)
    await waitFor(() => {
      expect(readPublicProjectTracking).toHaveBeenCalled()
    })
    setLocation({ hash: `#${TOKEN_B}` })
    window.dispatchEvent(new Event("hashchange"))
    resolveA({ ok: true, kind: "ready", projection: projectionA })
    expect(await screen.findByText("Public rebuild B")).toBeInTheDocument()
    expect(screen.queryByText("Public rebuild A")).not.toBeInTheDocument()
  })

  it("revalidates when a cached page is restored", async () => {
    readPublicProjectTracking
      .mockResolvedValueOnce({ ok: true, kind: "ready", projection: projectionA })
      .mockResolvedValueOnce({
        ok: false,
        kind: "unavailable",
        retry: false,
        message: "This tracking link is unavailable.",
      })
    render(<PublicProjectTrackPage />)
    expect(await screen.findByText("Public rebuild A")).toBeInTheDocument()
    window.dispatchEvent(new PageTransitionEvent("pageshow", { persisted: true }))
    expect(await screen.findByText("This tracking link is unavailable.")).toBeInTheDocument()
    expect(screen.queryByText("Public rebuild A")).not.toBeInTheDocument()
  })

  it("lets a signed-out visitor open /track through the application routes", async () => {
    readPublicProjectTracking.mockResolvedValue({ ok: true, kind: "ready", projection: projectionA })
    render(
      <MemoryRouter initialEntries={["/track"]}>
        <App />
      </MemoryRouter>,
    )
    expect(await screen.findByText("Public rebuild A")).toBeInTheDocument()
    expect(screen.queryByText("Choose your sign-in page")).not.toBeInTheDocument()
    expect(screen.queryByText("Checking your session")).not.toBeInTheDocument()
  })

  it("aborts an in-flight request when the page unmounts", async () => {
    let abortSignal
    readPublicProjectTracking.mockImplementation((_token, { signal }) => {
      abortSignal = signal
      return new Promise(() => {})
    })
    const view = render(<PublicProjectTrackPage />)
    await waitFor(() => {
      expect(readPublicProjectTracking).toHaveBeenCalled()
    })
    view.unmount()
    expect(abortSignal.aborted).toBe(true)
  })
})
