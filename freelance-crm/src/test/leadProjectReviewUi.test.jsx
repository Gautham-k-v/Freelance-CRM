import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { describe, expect, it, vi } from "vitest"
import LeadProjectReview from "../components/leads/LeadProjectReview.jsx"

const rows = [
  {
    lead_id: 2,
    lead_name: "sadf",
    lead_client_user_id: "client-1",
    client_full_name: "Original Client",
    client_status: "active",
    client_eligible: true,
    project_id: 11,
    project_name: "Unassigned site",
    project_status: "pending",
    project_client_user_id: null,
    link_state: "unassigned",
    eligible_for_linking: true,
  },
  {
    lead_id: 2,
    lead_name: "sadf",
    lead_client_user_id: "client-1",
    client_full_name: "Original Client",
    client_status: "active",
    client_eligible: true,
    project_id: 12,
    project_name: "Already linked",
    project_status: "pending",
    project_client_user_id: "client-1",
    link_state: "same_client",
    eligible_for_linking: false,
  },
  {
    lead_id: 2,
    lead_name: "sadf",
    lead_client_user_id: "client-1",
    client_full_name: "Original Client",
    client_status: "active",
    client_eligible: true,
    project_id: 13,
    project_name: "Other client project",
    project_status: "in_progress",
    project_client_user_id: "client-2",
    link_state: "different_client",
    eligible_for_linking: false,
  },
]

describe("lead project review interface", () => {
  it("distinguishes eligible, same-client, and conflicting projects", () => {
    render(
      <LeadProjectReview
        leadName="sadf"
        review={{ rows, status: "ready", message: "" }}
        selectedIds={[]}
        confirming={false}
        linking={false}
        error=""
        onToggle={() => {}}
        onRequestLink={() => {}}
        onConfirmLink={() => {}}
        onCancelConfirm={() => {}}
        onSkip={() => {}}
        onRetry={() => {}}
      />,
    )

    expect(screen.getByText("Unassigned projects eligible for linking")).toBeInTheDocument()
    expect(screen.getByText("Projects already linked to the intended client")).toBeInTheDocument()
    expect(screen.getByText("Projects linked to a different client")).toBeInTheDocument()
    expect(screen.getByText("Unassigned site")).toBeInTheDocument()
    expect(screen.getByText("Already linked")).toBeInTheDocument()
    expect(screen.getByText("Other client project")).toBeInTheDocument()
    expect(screen.getByRole("button", { name: "Link selected projects" })).toBeDisabled()
    expect(screen.getAllByRole("checkbox")).toHaveLength(1)
  })

  it("requires confirmation before linking and can skip without submitting", async () => {
    const user = userEvent.setup()
    const onToggle = vi.fn()
    const onRequestLink = vi.fn()
    const onConfirmLink = vi.fn()
    const onSkip = vi.fn()

    const { rerender } = render(
      <LeadProjectReview
        leadName="sadf"
        review={{ rows, status: "ready", message: "" }}
        selectedIds={[]}
        confirming={false}
        linking={false}
        error=""
        onToggle={onToggle}
        onRequestLink={onRequestLink}
        onConfirmLink={onConfirmLink}
        onCancelConfirm={() => {}}
        onSkip={onSkip}
        onRetry={() => {}}
      />,
    )

    await user.click(screen.getByRole("checkbox"))
    expect(onToggle).toHaveBeenCalledWith(11)

    rerender(
      <LeadProjectReview
        leadName="sadf"
        review={{ rows, status: "ready", message: "" }}
        selectedIds={[11]}
        confirming={false}
        linking={false}
        error=""
        onToggle={onToggle}
        onRequestLink={onRequestLink}
        onConfirmLink={onConfirmLink}
        onCancelConfirm={() => {}}
        onSkip={onSkip}
        onRetry={() => {}}
      />,
    )

    await user.click(screen.getByRole("button", { name: "Link selected projects" }))
    expect(onRequestLink).toHaveBeenCalled()
    expect(onConfirmLink).not.toHaveBeenCalled()

    rerender(
      <LeadProjectReview
        leadName="sadf"
        review={{ rows, status: "ready", message: "" }}
        selectedIds={[11]}
        confirming
        linking={false}
        error=""
        onToggle={onToggle}
        onRequestLink={onRequestLink}
        onConfirmLink={onConfirmLink}
        onCancelConfirm={() => {}}
        onSkip={onSkip}
        onRetry={() => {}}
      />,
    )

    expect(screen.getByText(/This grants the client access/)).toBeInTheDocument()
    await user.click(screen.getByRole("button", { name: "Confirm project linking" }))
    expect(onConfirmLink).toHaveBeenCalled()

    rerender(
      <LeadProjectReview
        leadName="sadf"
        review={{ rows, status: "ready", message: "" }}
        selectedIds={[11]}
        confirming={false}
        linking={false}
        error=""
        onToggle={onToggle}
        onRequestLink={onRequestLink}
        onConfirmLink={onConfirmLink}
        onCancelConfirm={() => {}}
        onSkip={onSkip}
        onRetry={() => {}}
      />,
    )
    await user.click(screen.getByRole("button", { name: "Keep projects unlinked" }))
    expect(onSkip).toHaveBeenCalled()
  })

  it("shows loading, empty, and retry states", async () => {
    const user = userEvent.setup()
    const onRetry = vi.fn()
    const { rerender } = render(
      <LeadProjectReview
        leadName="sadf"
        review={{ rows: [], status: "loading", message: "" }}
        selectedIds={[]}
        confirming={false}
        linking={false}
        error=""
        onToggle={() => {}}
        onRequestLink={() => {}}
        onConfirmLink={() => {}}
        onCancelConfirm={() => {}}
        onSkip={() => {}}
        onRetry={onRetry}
      />,
    )
    expect(screen.getByText("Loading associated projects…")).toBeInTheDocument()

    rerender(
      <LeadProjectReview
        leadName="sadf"
        review={{ rows: [], status: "error", message: "Associated projects could not be loaded." }}
        selectedIds={[]}
        confirming={false}
        linking={false}
        error=""
        onToggle={() => {}}
        onRequestLink={() => {}}
        onConfirmLink={() => {}}
        onCancelConfirm={() => {}}
        onSkip={() => {}}
        onRetry={onRetry}
      />,
    )
    await user.click(screen.getByRole("button", { name: "Retry" }))
    expect(onRetry).toHaveBeenCalled()

    rerender(
      <LeadProjectReview
        leadName="sadf"
        review={{ rows: [], status: "ready", message: "" }}
        selectedIds={[]}
        confirming={false}
        linking={false}
        error=""
        onToggle={() => {}}
        onRequestLink={() => {}}
        onConfirmLink={() => {}}
        onCancelConfirm={() => {}}
        onSkip={() => {}}
        onRetry={onRetry}
      />,
    )
    expect(screen.getByText("No associated projects")).toBeInTheDocument()
  })
})
