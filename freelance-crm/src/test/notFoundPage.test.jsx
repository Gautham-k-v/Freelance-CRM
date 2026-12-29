import { render, screen } from "@testing-library/react"
import { MemoryRouter } from "react-router-dom"
import { describe, expect, it, vi } from "vitest"
import { readFileSync } from "node:fs"
import { resolve } from "node:path"
import NotFoundPage from "../pages/NotFoundPage.jsx"
import { useAuth } from "../context/AuthContext.jsx"

vi.mock("../lib/supabase.js", () => ({
  supabase: null,
  getSupabaseConfigError: () => "Supabase is not configured.",
}))

vi.mock("../context/AuthContext.jsx", async () => {
  const actual = await vi.importActual("../context/AuthContext.jsx")
  return {
    ...actual,
    useAuth: vi.fn(),
  }
})

function renderNotFound(overrides = {}) {
  useAuth.mockReturnValue({
    ready: true,
    session: null,
    profile: null,
    ...overrides,
  })
  return render(
    <MemoryRouter>
      <NotFoundPage />
    </MemoryRouter>,
  )
}

describe("dedicated not-found page", () => {
  it("sends signed-out visitors to login without exposing workspace data", () => {
    renderNotFound()
    expect(screen.getByRole("heading", { name: "Page not found" })).toBeInTheDocument()
    expect(screen.getByText("This address is not a Freelance CRM page.")).toBeInTheDocument()
    expect(screen.getByRole("link", { name: "Sign in" })).toHaveAttribute("href", "/login")
    expect(screen.queryByText(/dashboard|invoice|meeting/i)).not.toBeInTheDocument()
  })

  it("returns each signed-in role to its existing home", () => {
    const homes = [
      ["admin", "/dashboard"],
      ["developer", "/work"],
      ["client", "/portal"],
      ["employer", "/company"],
    ]
    for (const [role, home] of homes) {
      const view = renderNotFound({
        session: { user: { id: "user-1" } },
        profile: { role, status: "active" },
      })
      expect(screen.getByRole("link", { name: "Return to workspace" })).toHaveAttribute("href", home)
      view.unmount()
    }
  })

  it("keeps unmatched application routes on the branded page and leaves tracking isolated", () => {
    const app = readFileSync(resolve(import.meta.dirname, "../App.jsx"), "utf8")
    const main = readFileSync(resolve(import.meta.dirname, "../main.jsx"), "utf8")
    expect(app).toContain('<Route path="*" element={<NotFoundPage />} />')
    expect(app).not.toContain("RoleRedirect")
    expect(app.indexOf('path="/track"')).toBeLessThan(app.indexOf('path="*"'))
    expect(main).toContain("isPublicTrackingPath")
    expect(main).not.toMatch(/from ["']\.\/pages\/NotFoundPage\.jsx["']/)
  })
})
