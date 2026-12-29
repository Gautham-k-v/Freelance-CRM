import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { beforeEach, describe, expect, it, vi } from "vitest"
import LeadsAdminPage from "../pages/LeadsAdminPage.jsx"

const fetchLeads = vi.fn()

vi.mock("../lib/leadsApi.js", () => ({
  convertLead: vi.fn(),
  createLead: vi.fn(),
  deleteLead: vi.fn(),
  fetchLeadById: vi.fn(),
  fetchLeads: (...args) => fetchLeads(...args),
  linkLeadUnassignedProjects: vi.fn(),
  reviewConvertedLeadProjects: vi.fn(),
  unlinkLead: vi.fn(),
  updateLead: vi.fn(),
}))

function lead(id, name) {
  return {
    id,
    name,
    company_name: "Acme",
    email: `lead-${id}@example.invalid`,
    phone: "",
    source: "",
    service_required: "",
    budget: null,
    status: "new",
    client_user_id: null,
    converted_at: null,
    created_at: `2026-12-${String(id).padStart(2, "0")}T00:00:00Z`,
    updated_at: `2026-12-${String(id).padStart(2, "0")}T00:00:00Z`,
  }
}

describe("lead list pagination", () => {
  beforeEach(() => {
    fetchLeads.mockResolvedValue({
      rows: Array.from({ length: 9 }, (_, index) => lead(index + 1, `Lead ${index + 1}`)),
      status: "ready",
      message: "",
      truncated: false,
    })
  })

  it("shows eight leads per page and moves to the next page", async () => {
    const user = userEvent.setup()
    render(<LeadsAdminPage />)
    expect((await screen.findAllByText("Lead 9")).length).toBeGreaterThan(0)
    expect(screen.queryByText("Lead 1")).not.toBeInTheDocument()
    await user.click(screen.getByRole("button", { name: "Next" }))
    expect((await screen.findAllByText("Lead 1")).length).toBeGreaterThan(0)
    expect(screen.queryByText("Lead 9")).not.toBeInTheDocument()
  })
})
