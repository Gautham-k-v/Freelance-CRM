import { render, screen } from "@testing-library/react"
import { MemoryRouter } from "react-router-dom"
import { describe, expect, it } from "vitest"
import AccountReadinessIndicators from "../components/approval/AccountReadinessIndicators.jsx"
import EmployerRoster from "../components/employers/EmployerRoster.jsx"
import DeveloperRoster from "../components/developers/DeveloperRoster.jsx"

const pendingReadiness = {
  user_id: "emp-pending",
  email_verified: true,
  password_ready: false,
  google_ready: false,
  approval_eligible: false,
  status: "pending_approval",
  ineligible_reason: "A password or verified Google credential must be ready before this account can become active.",
}

const activeReadiness = {
  user_id: "emp-active",
  email_verified: true,
  password_ready: true,
  google_ready: true,
  approval_eligible: false,
  status: "active",
  ineligible_reason: "That account is not waiting for approval.",
}

describe("account readiness layout", () => {
  it("keeps compact pending readiness to a stacked summary without the long reason", () => {
    render(
      <AccountReadinessIndicators
        compact
        accountStatus="pending_approval"
        readiness={pendingReadiness}
        readinessStatus="ready"
      />,
    )
    expect(screen.getByText("Email")).toBeInTheDocument()
    expect(screen.getByText("Not eligible")).toBeInTheDocument()
    expect(screen.queryByText(/password or verified Google credential/i)).not.toBeInTheDocument()
  })

  it("does not present active-account lifecycle text as a compact table error", () => {
    render(
      <AccountReadinessIndicators
        compact
        accountStatus="active"
        readiness={activeReadiness}
        readinessStatus="ready"
      />,
    )
    expect(screen.getByText("Verified")).toBeInTheDocument()
    expect(screen.queryByText("Not eligible")).not.toBeInTheDocument()
    expect(screen.queryByText("That account is not waiting for approval.")).not.toBeInTheDocument()
  })

  it("keeps the authoritative ineligible reason on the full readiness panel", () => {
    render(
      <AccountReadinessIndicators
        accountStatus="active"
        readiness={activeReadiness}
        readinessStatus="ready"
      />,
    )
    expect(screen.getByText("Not eligible")).toBeInTheDocument()
    expect(screen.getByText("That account is not waiting for approval.")).toBeInTheDocument()
  })

  it("uses compact readiness in employer and employee tables", () => {
    render(
      <MemoryRouter>
        <EmployerRoster
          employers={[{
            id: 8,
            user_id: "emp-active",
            company_name: "Northwind Employer Company With A Long Trading Name",
            created_at: "2026-12-01T00:00:00Z",
            profile: {
              full_name: "Alexandria Catherine Employer",
              email: "alexandria.catherine.employer.long@example.invalid",
              status: "active",
              account_origin: "public",
            },
          }]}
          projectCounts={{}}
          readinessState={{ status: "ready", byId: { "emp-active": activeReadiness } }}
          onEdit={() => {}}
          onStatus={() => {}}
          onResend={() => {}}
          onReview={() => {}}
        />
        <DeveloperRoster
          developers={[{
            id: 9,
            user_id: "emp-pending",
            designation: "Principal Engineer",
            employment_type: "full_time",
            created_at: "2026-12-01T00:00:00Z",
            profile: {
              full_name: "Pending Developer",
              email: "pending.developer@example.invalid",
              status: "pending_approval",
              account_origin: "public",
            },
          }]}
          assignmentCounts={{}}
          taskCounts={{ status: "ready", counts: {} }}
          readinessState={{ status: "ready", byId: { "emp-pending": pendingReadiness } }}
          onEdit={() => {}}
          onStatus={() => {}}
          onResend={() => {}}
          onReview={() => {}}
        />
      </MemoryRouter>,
    )
    expect(screen.getAllByText("Created").length).toBeGreaterThan(0)
    expect(screen.queryByText("That account is not waiting for approval.")).not.toBeInTheDocument()
    expect(screen.getAllByText("Not eligible").length).toBeGreaterThan(0)
  })
})
