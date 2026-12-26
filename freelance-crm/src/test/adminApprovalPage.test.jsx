import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { MemoryRouter } from "react-router-dom"
import { beforeEach, describe, expect, it, vi } from "vitest"
import DevelopersAdminPage from "../pages/DevelopersAdminPage.jsx"
import { useAuth } from "../context/AuthContext.jsx"

const fetchDevelopers = vi.fn()
const setDeveloperStatus = vi.fn()
const fetchAccountReadiness = vi.fn()
const fetchAccountAuditHistory = vi.fn()

vi.mock("../context/AuthContext.jsx", () => ({
  useAuth: vi.fn(),
}))

vi.mock("../lib/developersApi.js", () => ({
  fetchDevelopers: (...args) => fetchDevelopers(...args),
  fetchAssignmentCounts: async () => ({ connected: true, counts: {} }),
  resendDeveloperInvite: vi.fn(),
  saveDeveloperDetails: vi.fn(),
  createDeveloperAccount: vi.fn(),
  setDeveloperStatus: (...args) => setDeveloperStatus(...args),
}))

vi.mock("../lib/tasksApi.js", async () => {
  const actual = await vi.importActual("../lib/tasksApi.js")
  return {
    ...actual,
    fetchTaskCounts: async () => ({ connected: true, counts: {}, message: "" }),
  }
})

vi.mock("../lib/accountReadiness.js", async () => {
  const actual = await vi.importActual("../lib/accountReadiness.js")
  return {
    ...actual,
    fetchAccountReadiness: (...args) => fetchAccountReadiness(...args),
  }
})

vi.mock("../lib/accountAudit.js", async () => {
  const actual = await vi.importActual("../lib/accountAudit.js")
  return {
    ...actual,
    fetchAccountAuditHistory: (...args) => fetchAccountAuditHistory(...args),
  }
})

const pendingDeveloper = {
  id: 21,
  user_id: "dev-public",
  designation: "Engineer",
  employment_type: "contract",
  created_at: "2026-12-01T00:00:00Z",
  profile: {
    full_name: "Public Developer",
    email: "public.dev@example.invalid",
    status: "pending_approval",
    account_origin: "public",
    created_at: "2026-12-01T00:00:00Z",
  },
}

describe("developers approval page", () => {
  beforeEach(() => {
    useAuth.mockReturnValue({ profile: { id: "admin-1", role: "admin", status: "active" } })
    fetchDevelopers.mockResolvedValue({ status: "ready", rows: [pendingDeveloper], message: "" })
    fetchAccountReadiness.mockResolvedValue({
      status: "ready",
      message: "",
      rows: [],
      byId: {
        "dev-public": {
          user_id: "dev-public",
          email_verified: true,
          password_ready: false,
          google_ready: true,
          approval_eligible: true,
          registered_at: "2026-12-01T00:00:00Z",
        },
      },
    })
    fetchAccountAuditHistory.mockResolvedValue({ status: "ready", rows: [], total: 0, message: "" })
    setDeveloperStatus.mockReset()
  })

  it("refreshes after a stale approval conflict and does not retry automatically", async () => {
    const user = userEvent.setup()
    setDeveloperStatus.mockResolvedValue("The account status has changed. Reload and try again.")
    render(
      <MemoryRouter>
        <DevelopersAdminPage />
      </MemoryRouter>,
    )
    expect(await screen.findByText("Waiting for administrator review")).toBeInTheDocument()
    await user.click(screen.getAllByRole("button", { name: "Review" })[0])
    await user.click(screen.getByRole("button", { name: "Approve" }))
    await user.click(screen.getByRole("button", { name: "Confirm approval" }))
    expect(await screen.findByText("The account status has changed. Reload and try again.")).toBeInTheDocument()
    expect(setDeveloperStatus).toHaveBeenCalledTimes(1)
    expect(setDeveloperStatus).toHaveBeenCalledWith("dev-public", "active", "pending_approval", undefined)
    expect(fetchDevelopers.mock.calls.length).toBeGreaterThan(1)
  })
})
