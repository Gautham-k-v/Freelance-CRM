import { render, screen, waitFor } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { MemoryRouter } from "react-router-dom"
import { beforeEach, describe, expect, it, vi } from "vitest"
import DeveloperRoster from "../components/developers/DeveloperRoster.jsx"
import EmployerRoster from "../components/employers/EmployerRoster.jsx"
import ClientRoster from "../components/clients/ClientRoster.jsx"
import AccountReviewDialog from "../components/approval/AccountReviewDialog.jsx"
import AccountAuditHistory from "../components/approval/AccountAuditHistory.jsx"
import AccountDecisionNotice from "../components/approval/AccountDecisionNotice.jsx"
import { RequireAuth } from "../components/RequireAuth.jsx"
import { useAuth } from "../context/AuthContext.jsx"

const fetchAccountAuditHistory = vi.fn()
const fetchOwnDecisionNotice = vi.fn()

vi.mock("../context/AuthContext.jsx", () => ({
  useAuth: vi.fn(),
}))

vi.mock("../lib/accountAudit.js", async () => {
  const actual = await vi.importActual("../lib/accountAudit.js")
  return {
    ...actual,
    fetchAccountAuditHistory: (...args) => fetchAccountAuditHistory(...args),
  }
})

vi.mock("../lib/accountDecisionNotice.js", () => ({
  fetchOwnDecisionNotice: (...args) => fetchOwnDecisionNotice(...args),
}))

const pendingPublic = {
  id: 11,
  user_id: "dev-public",
  designation: "Engineer",
  employment_type: "full_time",
  created_at: "2026-12-01T00:00:00Z",
  profile: {
    full_name: "Public Developer",
    email: "public.dev@example.invalid",
    status: "pending_approval",
    account_origin: "public",
  },
}

const pendingInvited = {
  ...pendingPublic,
  id: 12,
  user_id: "dev-invited",
  profile: {
    ...pendingPublic.profile,
    full_name: "Invited Developer",
    email: "invited.dev@example.invalid",
    account_origin: null,
  },
}

const googleReady = {
  status: "ready",
  byId: {
    "dev-public": {
      user_id: "dev-public",
      email_verified: true,
      password_ready: false,
      google_ready: true,
      approval_eligible: true,
      registered_at: "2026-12-01T00:00:00Z",
    },
    "dev-invited": {
      user_id: "dev-invited",
      email_verified: true,
      password_ready: false,
      google_ready: false,
      approval_eligible: false,
      ineligible_reason: "A password or verified Google credential must be ready before this account can become active.",
    },
  },
}

describe("administrator approval interface", () => {
  beforeEach(() => {
    fetchAccountAuditHistory.mockReset()
    fetchOwnDecisionNotice.mockReset()
    fetchAccountAuditHistory.mockResolvedValue({ status: "ready", rows: [], total: 0, message: "" })
    fetchOwnDecisionNotice.mockResolvedValue({ status: "empty", notice: null, message: "" })
  })

  it("shows public origin and hides invite resend for public developers", () => {
    render(
      <MemoryRouter>
        <DeveloperRoster
          developers={[pendingPublic]}
          assignmentCounts={{}}
          taskCounts={{ status: "ready", counts: {} }}
          readinessState={googleReady}
          onEdit={() => {}}
          onStatus={() => {}}
          onResend={() => {}}
          onReview={() => {}}
        />
      </MemoryRouter>,
    )
    expect(screen.getAllByText("Public registration").length).toBeGreaterThan(0)
    expect(screen.queryByRole("button", { name: "Resend invite" })).not.toBeInTheDocument()
    expect(screen.getAllByRole("button", { name: "Review" }).length).toBeGreaterThan(0)
  })

  it("preserves invite resend for invited developers", () => {
    render(
      <MemoryRouter>
        <DeveloperRoster
          developers={[pendingInvited]}
          assignmentCounts={{}}
          taskCounts={{ status: "ready", counts: {} }}
          readinessState={googleReady}
          onEdit={() => {}}
          onStatus={() => {}}
          onResend={() => {}}
          onReview={() => {}}
        />
      </MemoryRouter>,
    )
    expect(screen.getAllByText("Administrator invitation").length).toBeGreaterThan(0)
    expect(screen.getAllByRole("button", { name: "Resend invite" }).length).toBeGreaterThan(0)
  })

  it("hides employer and client resend when origin is unverified or public", () => {
    render(
      <MemoryRouter>
        <EmployerRoster
          employers={[{
            id: 3,
            user_id: "emp-public",
            company_name: "Public Co",
            created_at: "2026-12-01T00:00:00Z",
            profile: { full_name: "Public Employer", email: "emp@example.invalid", status: "pending_approval", account_origin: "public" },
          }]}
          projectCounts={{}}
          readinessState={{ status: "ready", byId: {} }}
          onEdit={() => {}}
          onStatus={() => {}}
          onResend={() => {}}
          onReview={() => {}}
        />
        <ClientRoster
          clients={[{
            id: 4,
            user_id: "cli-unknown",
            company_name: "Client Co",
            created_at: "2026-12-01T00:00:00Z",
            profile: { full_name: "Unknown Client", email: "cli@example.invalid", status: "pending_approval" },
          }]}
          projectCounts={{}}
          onEdit={() => {}}
          onStatus={() => {}}
          onResend={() => {}}
          onReview={() => {}}
        />
      </MemoryRouter>,
    )
    expect(screen.queryByRole("button", { name: "Resend invite" })).not.toBeInTheDocument()
    expect(screen.getAllByRole("button", { name: "Review" }).length).toBeGreaterThan(0)
  })

  it("shows readiness loading and error states", () => {
    const { rerender } = render(
      <MemoryRouter>
        <DeveloperRoster
          developers={[pendingPublic]}
          assignmentCounts={{}}
          taskCounts={{ status: "ready", counts: {} }}
          readinessState={{ status: "loading", byId: {} }}
          onEdit={() => {}}
          onStatus={() => {}}
          onResend={() => {}}
          onReview={() => {}}
        />
      </MemoryRouter>,
    )
    expect(screen.getAllByText("Checking readiness…").length).toBeGreaterThan(0)
    rerender(
      <MemoryRouter>
        <DeveloperRoster
          developers={[pendingPublic]}
          assignmentCounts={{}}
          taskCounts={{ status: "ready", counts: {} }}
          readinessState={{ status: "error", byId: {} }}
          onEdit={() => {}}
          onStatus={() => {}}
          onResend={() => {}}
          onReview={() => {}}
        />
      </MemoryRouter>,
    )
    expect(screen.getAllByText("Readiness could not be verified.").length).toBeGreaterThan(0)
  })

  it("allows Google-only approval and disables incomplete credential approval", async () => {
    const user = userEvent.setup()
    const onApprove = vi.fn()
    const { rerender } = render(
      <MemoryRouter>
        <AccountReviewDialog
          account={{
            userId: "dev-public",
            fullName: "Public Developer",
            email: "public.dev@example.invalid",
            role: "Developer",
            origin: "public",
            registeredAt: "2026-12-01T00:00:00Z",
            status: "pending_approval",
          }}
          readinessState={googleReady}
          saving={false}
          onClose={() => {}}
          onApprove={onApprove}
          onReject={() => {}}
        />
      </MemoryRouter>,
    )
    expect(screen.getByText("Eligible")).toBeInTheDocument()
    await user.click(screen.getByRole("button", { name: "Approve" }))
    await user.click(screen.getByRole("button", { name: "Confirm approval" }))
    expect(onApprove).toHaveBeenCalledTimes(1)

    rerender(
      <MemoryRouter>
        <AccountReviewDialog
          key="invited"
          account={{
            userId: "dev-invited",
            fullName: "Invited Developer",
            email: "invited.dev@example.invalid",
            role: "Developer",
            origin: null,
            status: "pending_approval",
          }}
          readinessState={googleReady}
          saving={false}
          onClose={() => {}}
          onApprove={onApprove}
          onReject={() => {}}
        />
      </MemoryRouter>,
    )
    expect(screen.getByRole("button", { name: "Approve" })).toBeDisabled()
    expect(screen.getAllByText(/password or verified Google credential/i).length).toBeGreaterThan(0)
  })

  it("collects an optional rejection reason and prevents duplicate submission", async () => {
    const user = userEvent.setup()
    const onReject = vi.fn()
    const { rerender } = render(
      <MemoryRouter>
        <AccountReviewDialog
          account={{
            userId: "dev-public",
            fullName: "Public Developer",
            email: "public.dev@example.invalid",
            role: "Developer",
            origin: "public",
            status: "pending_approval",
          }}
          readinessState={googleReady}
          saving={false}
          onClose={() => {}}
          onApprove={() => {}}
          onReject={onReject}
        />
      </MemoryRouter>,
    )
    await user.click(screen.getByRole("button", { name: "Reject" }))
    await user.type(screen.getByLabelText("Rejection reason (optional)"), "Incomplete portfolio")
    await user.click(screen.getByRole("button", { name: "Confirm rejection" }))
    expect(onReject).toHaveBeenCalledWith("Incomplete portfolio")

    rerender(
      <MemoryRouter>
        <AccountReviewDialog
          account={{
            userId: "dev-public",
            fullName: "Public Developer",
            email: "public.dev@example.invalid",
            role: "Developer",
            origin: "public",
            status: "pending_approval",
          }}
          readinessState={googleReady}
          saving
          onClose={() => {}}
          onApprove={() => {}}
          onReject={onReject}
        />
      </MemoryRouter>,
    )
    expect(screen.getByRole("button", { name: "Saving…" })).toBeDisabled()
  })

  it("renders administrator audit history", async () => {
    fetchAccountAuditHistory.mockResolvedValue({
      status: "ready",
      total: 1,
      message: "",
      rows: [{
        id: "audit-1",
        previous_status: "pending_approval",
        new_status: "rejected",
        actor_name: "Original Admin",
        reason: "Incomplete portfolio",
        created_at: "2026-12-20T10:00:00Z",
      }],
    })
    render(<AccountAuditHistory userId="dev-public" />)
    expect(await screen.findByText("Rejected")).toBeInTheDocument()
    expect(screen.getByText(/Original Admin/)).toBeInTheDocument()
    expect(screen.getByText("Reason: Incomplete portfolio")).toBeInTheDocument()
  })

  it("renders the signed-in account decision notice as plain text", async () => {
    fetchOwnDecisionNotice.mockResolvedValue({
      status: "ready",
      message: "",
      notice: {
        id: "n1",
        event_type: "account.rejected",
        title: "Account not approved",
        body: "<script>alert(1)</script>",
        created_at: "2026-12-20T10:00:00Z",
      },
    })
    render(<AccountDecisionNotice status="rejected" userId="dev-public" />)
    expect(await screen.findByText("Account not approved")).toBeInTheDocument()
    expect(screen.getByText("<script>alert(1)</script>")).toBeInTheDocument()
  })

  it("keeps pending and rejected accounts outside the workspace and shows logout", async () => {
    useAuth.mockReturnValue({
      ready: true,
      session: { user: { id: "1" } },
      profile: { role: "developer", status: "pending_approval", account_origin: "public" },
      profileIssue: "",
      signOut: vi.fn(),
    })
    render(
      <MemoryRouter>
        <RequireAuth />
      </MemoryRouter>,
    )
    expect(screen.getByText("Waiting for approval")).toBeInTheDocument()
    expect(screen.getByRole("button", { name: "Sign out" })).toBeInTheDocument()
    await waitFor(() => expect(fetchOwnDecisionNotice).toHaveBeenCalled())
  })
})
