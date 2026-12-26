import { render, screen, waitFor } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { beforeEach, describe, expect, it, vi } from "vitest"
import LeadsAdminPage from "../pages/LeadsAdminPage.jsx"

const fetchLeads = vi.fn()
const fetchLeadById = vi.fn()
const reviewConvertedLeadProjects = vi.fn()
const linkLeadUnassignedProjects = vi.fn()

vi.mock("../lib/leadsApi.js", () => ({
  convertLead: vi.fn(),
  createLead: vi.fn(),
  deleteLead: vi.fn(),
  fetchLeadById: (...args) => fetchLeadById(...args),
  fetchLeads: (...args) => fetchLeads(...args),
  linkLeadUnassignedProjects: (...args) => linkLeadUnassignedProjects(...args),
  reviewConvertedLeadProjects: (...args) => reviewConvertedLeadProjects(...args),
  unlinkLead: vi.fn(),
  updateLead: vi.fn(),
}))

const lead = {
  id: 2,
  name: "sadf",
  company_name: "docex",
  email: "lead@example.invalid",
  phone: "",
  source: "",
  service_required: "",
  budget: null,
  status: "won",
  client_user_id: "client-a",
  converted_at: "2026-12-26T00:00:00Z",
  created_at: "2026-12-01T00:00:00Z",
  updated_at: "2026-12-26T00:00:00Z",
}

function reviewRows(clientId, clientName, extras = {}) {
  return [
    {
      lead_id: 2,
      lead_name: "sadf",
      lead_client_user_id: clientId,
      client_full_name: clientName,
      client_status: "active",
      client_eligible: true,
      project_id: 11,
      project_name: "Unassigned site",
      project_status: "pending",
      project_client_user_id: extras.projectClient ?? null,
      link_state: extras.linkState ?? "unassigned",
      eligible_for_linking: extras.eligible ?? true,
    },
  ]
}

async function openConfirm(user) {
  render(<LeadsAdminPage />)
  await screen.findAllByRole("button", { name: "Review projects" })
  await user.click(screen.getAllByRole("button", { name: "Review projects" })[0])
  await screen.findByText("Unassigned site")
  await user.click(screen.getByRole("checkbox"))
  await user.click(screen.getByRole("button", { name: "Link selected projects" }))
  await screen.findByRole("button", { name: "Confirm project linking" })
}

describe("lead project linking confirmation", () => {
  beforeEach(() => {
    fetchLeads.mockResolvedValue({ rows: [lead], status: "ready", message: "", truncated: false })
    fetchLeadById.mockResolvedValue({ row: lead, status: "ready", message: "" })
    reviewConvertedLeadProjects.mockResolvedValue({
      rows: reviewRows("client-a", "Client A"),
      status: "ready",
      message: "",
    })
    linkLeadUnassignedProjects.mockResolvedValue({ ok: true, linked: 1, message: "1 project was linked." })
  })

  it("links the originally confirmed client after a normal confirmation", async () => {
    const user = userEvent.setup()
    await openConfirm(user)
    await user.click(screen.getByRole("button", { name: "Confirm project linking" }))
    await waitFor(() => {
      expect(linkLeadUnassignedProjects).toHaveBeenCalledWith(2, "client-a", [11])
    })
  })

  it("does not replace the confirmed client when the lead association changes", async () => {
    const user = userEvent.setup()
    await openConfirm(user)
    reviewConvertedLeadProjects.mockResolvedValue({
      rows: reviewRows("client-b", "Client B"),
      status: "ready",
      message: "",
    })
    await user.click(screen.getByRole("button", { name: "Confirm project linking" }))
    await screen.findByText(/client association changed/i)
    expect(linkLeadUnassignedProjects).not.toHaveBeenCalled()
    expect(screen.queryByRole("button", { name: "Confirm project linking" })).not.toBeInTheDocument()
  })

  it("rejects a stale selection when project eligibility changes", async () => {
    const user = userEvent.setup()
    await openConfirm(user)
    reviewConvertedLeadProjects.mockResolvedValue({
      rows: reviewRows("client-a", "Client A", {
        projectClient: "client-b",
        linkState: "different_client",
        eligible: false,
      }),
      status: "ready",
      message: "",
    })
    await user.click(screen.getByRole("button", { name: "Confirm project linking" }))
    await screen.findByText(/no longer eligible/i)
    expect(linkLeadUnassignedProjects).not.toHaveBeenCalled()
  })

  it("does not link when confirmation is cancelled", async () => {
    const user = userEvent.setup()
    await openConfirm(user)
    await user.click(screen.getByRole("button", { name: "Cancel" }))
    expect(linkLeadUnassignedProjects).not.toHaveBeenCalled()
    expect(screen.getByRole("button", { name: "Link selected projects" })).toBeInTheDocument()
  })

  it("allows a new explicit confirmation after the lead client changes", async () => {
    const user = userEvent.setup()
    await openConfirm(user)
    reviewConvertedLeadProjects.mockResolvedValue({
      rows: reviewRows("client-b", "Client B"),
      status: "ready",
      message: "",
    })
    await user.click(screen.getByRole("button", { name: "Confirm project linking" }))
    await screen.findByText(/client association changed/i)
    await user.click(screen.getByRole("checkbox"))
    await user.click(screen.getByRole("button", { name: "Link selected projects" }))
    await user.click(await screen.findByRole("button", { name: "Confirm project linking" }))
    await waitFor(() => {
      expect(linkLeadUnassignedProjects).toHaveBeenCalledWith(2, "client-b", [11])
    })
  })

  it("does not submit a second link while the first confirmation is saving", async () => {
    const user = userEvent.setup()
    let release
    linkLeadUnassignedProjects.mockImplementation(() => new Promise((resolve) => {
      release = () => resolve({ ok: true, linked: 1, message: "1 project was linked." })
    }))
    await openConfirm(user)
    await user.click(screen.getByRole("button", { name: "Confirm project linking" }))
    await screen.findByRole("button", { name: "Linking…" })
    await user.click(screen.getByRole("button", { name: "Linking…" }))
    expect(linkLeadUnassignedProjects).toHaveBeenCalledTimes(1)
    release()
    await screen.findByText("1 project was linked.")
  })

  it("keeps skip and later review available without linking", async () => {
    const user = userEvent.setup()
    render(<LeadsAdminPage />)
    await screen.findAllByRole("button", { name: "Review projects" })
    await user.click(screen.getAllByRole("button", { name: "Review projects" })[0])
    await screen.findByText("Unassigned site")
    await user.click(screen.getByRole("button", { name: "Keep projects unlinked" }))
    expect(linkLeadUnassignedProjects).not.toHaveBeenCalled()
    await user.click(screen.getAllByRole("button", { name: "Review projects" })[0])
    await screen.findByText("Unassigned site")
    expect(screen.getByRole("button", { name: "Link selected projects" })).toBeDisabled()
  })
})
