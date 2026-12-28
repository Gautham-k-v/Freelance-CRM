import { render, screen, waitFor } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { beforeEach, describe, expect, it, vi } from "vitest"
import ProjectTrackingPanel from "../components/projects/ProjectTrackingPanel.jsx"

const TOKEN = "C".repeat(43)
const readProjectPublicProfile = vi.fn()
const readProjectTrackingLinkStatus = vi.fn()
const generateProjectTrackingLink = vi.fn()
const rotateProjectTrackingLink = vi.fn()
const revokeProjectTrackingLink = vi.fn()
const readProjectPublicContent = vi.fn()
const copyText = vi.fn()
const authState = {
  session: { user: { id: "admin-1" } },
  profile: { role: "admin", status: "active" },
}

vi.mock("../context/AuthContext.jsx", () => ({
  useAuth: () => authState,
}))

vi.mock("../lib/clipboard.js", () => ({
  copyText: (...args) => copyText(...args),
}))

vi.mock("../lib/projectTrackingApi.js", async () => {
  const actual = await vi.importActual("../lib/projectTrackingApi.js")
  return {
    ...actual,
    readProjectPublicProfile: (...args) => readProjectPublicProfile(...args),
    readProjectTrackingLinkStatus: (...args) => readProjectTrackingLinkStatus(...args),
    generateProjectTrackingLink: (...args) => generateProjectTrackingLink(...args),
    rotateProjectTrackingLink: (...args) => rotateProjectTrackingLink(...args),
    revokeProjectTrackingLink: (...args) => revokeProjectTrackingLink(...args),
    readProjectPublicContent: (...args) => readProjectPublicContent(...args),
  }
})

function profile(overrides = {}) {
  return {
    ok: true,
    profile: {
      project_id: 9,
      sharing_enabled: true,
      public_title: "Public rebuild",
      public_status: "in_progress",
      show_progress: false,
      show_deadline: false,
      updated_at: "2026-12-27T01:00:00Z",
      ...overrides,
    },
  }
}

function activeLink(overrides = {}) {
  return {
    link_id: "11111111-1111-1111-1111-111111111111",
    label: null,
    created_at: "2026-12-27T01:10:00Z",
    expires_at: "2027-03-27T01:10:00Z",
    revoked_at: null,
    usable: true,
    ...overrides,
  }
}

describe("administrator tracking link management", () => {
  beforeEach(() => {
    authState.session = { user: { id: "admin-1" } }
    authState.profile = { role: "admin", status: "active" }
    readProjectPublicProfile.mockReset()
    readProjectTrackingLinkStatus.mockReset()
    generateProjectTrackingLink.mockReset()
    rotateProjectTrackingLink.mockReset()
    revokeProjectTrackingLink.mockReset()
    copyText.mockReset()
    readProjectPublicProfile.mockResolvedValue(profile())
    readProjectTrackingLinkStatus.mockResolvedValue({ ok: true, links: [] })
    readProjectPublicContent.mockResolvedValue({ ok: true, milestones: [], updates: [] })
    generateProjectTrackingLink.mockResolvedValue({
      ok: true,
      linkId: "11111111-1111-1111-1111-111111111111",
      expiresAt: "2027-03-27T01:10:00Z",
      trackingToken: TOKEN,
    })
    rotateProjectTrackingLink.mockResolvedValue({
      ok: true,
      linkId: "22222222-2222-2222-2222-222222222222",
      expiresAt: "2027-03-27T02:00:00Z",
      trackingToken: "D".repeat(43),
    })
    revokeProjectTrackingLink.mockResolvedValue({ ok: true })
    copyText.mockResolvedValue({ ok: true, fallback: false })
  })

  it("enables generation only when sharing is on and no usable link exists", async () => {
    render(<ProjectTrackingPanel projectId={9} />)
    expect(await screen.findByRole("button", { name: "Generate tracking link" })).toBeEnabled()
    readProjectTrackingLinkStatus.mockResolvedValue({ ok: true, links: [activeLink()] })
    render(<ProjectTrackingPanel projectId={10} />)
    await waitFor(() => {
      expect(screen.getAllByRole("button", { name: "Generate tracking link" })[1]).toBeDisabled()
    })
  })

  it("rejects an invalid custom expiration before calling the generate RPC", async () => {
    const user = userEvent.setup()
    render(<ProjectTrackingPanel projectId={9} />)
    await screen.findByRole("button", { name: "Generate tracking link" })
    await user.clear(screen.getByLabelText("Link expiration in days"))
    await user.type(screen.getByLabelText("Link expiration in days"), "400")
    await user.click(screen.getByRole("button", { name: "Generate tracking link" }))
    expect(await screen.findByText("Expiration must be a whole number of days from 1 to 365.")).toBeInTheDocument()
    expect(generateProjectTrackingLink).not.toHaveBeenCalled()
  })

  it("shows the fragment URL once after generation and copies it only after a click", async () => {
    const user = userEvent.setup()
    readProjectTrackingLinkStatus
      .mockResolvedValueOnce({ ok: true, links: [] })
      .mockResolvedValue({ ok: true, links: [activeLink()] })
    render(<ProjectTrackingPanel projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Generate tracking link" }))
    const urlField = await screen.findByLabelText("One-time tracking URL")
    expect(urlField).toHaveValue(`http://localhost:3000/track#${TOKEN}`)
    expect(copyText).not.toHaveBeenCalled()
    await user.click(screen.getByRole("button", { name: "Copy tracking link" }))
    await waitFor(() => {
      expect(copyText).toHaveBeenCalledWith(`http://localhost:3000/track#${TOKEN}`)
    })
    expect(await screen.findByText("Tracking link copied.")).toBeInTheDocument()
    expect(screen.getByText("Tracking link copied.").textContent).not.toContain(TOKEN)
  })

  it("shows a manual copy fallback when the clipboard fails", async () => {
    const user = userEvent.setup()
    copyText.mockResolvedValue({ ok: false, fallback: true })
    render(<ProjectTrackingPanel projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Generate tracking link" }))
    await user.click(await screen.findByRole("button", { name: "Copy tracking link" }))
    expect(await screen.findByText("The tracking link could not be copied automatically. Select the URL and copy it manually.")).toBeInTheDocument()
  })

  it("clears the one-time URL when the display is dismissed", async () => {
    const user = userEvent.setup()
    render(<ProjectTrackingPanel projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Generate tracking link" }))
    expect(await screen.findByLabelText("One-time tracking URL")).toBeInTheDocument()
    await user.click(screen.getByRole("button", { name: "Dismiss URL" }))
    expect(screen.queryByLabelText("One-time tracking URL")).not.toBeInTheDocument()
    expect(screen.queryByDisplayValue(new RegExp(TOKEN))).not.toBeInTheDocument()
  })

  it("clears the one-time URL when the project changes", async () => {
    const user = userEvent.setup()
    const view = render(<ProjectTrackingPanel projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Generate tracking link" }))
    expect(await screen.findByLabelText("One-time tracking URL")).toBeInTheDocument()
    readProjectPublicProfile.mockResolvedValue(profile({ project_id: 10 }))
    view.rerender(<ProjectTrackingPanel projectId={10} />)
    await waitFor(() => {
      expect(screen.queryByLabelText("One-time tracking URL")).not.toBeInTheDocument()
    })
  })

  it("clears the one-time URL when administrator authorization is lost", async () => {
    const user = userEvent.setup()
    const view = render(<ProjectTrackingPanel projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Generate tracking link" }))
    expect(await screen.findByLabelText("One-time tracking URL")).toBeInTheDocument()
    authState.session = null
    authState.profile = null
    view.rerender(<ProjectTrackingPanel projectId={9} />)
    expect(await screen.findByText("An active administrator is required.")).toBeInTheDocument()
    expect(screen.queryByLabelText("One-time tracking URL")).not.toBeInTheDocument()
    authState.session = { user: { id: "admin-1" } }
    authState.profile = { role: "admin", status: "active" }
    view.rerender(<ProjectTrackingPanel projectId={9} />)
    expect(await screen.findByRole("heading", { name: "Public project tracking" })).toBeInTheDocument()
    expect(screen.queryByLabelText("One-time tracking URL")).not.toBeInTheDocument()
    expect(screen.queryByDisplayValue(new RegExp(TOKEN))).not.toBeInTheDocument()
  })

  it("ignores a late generate response after the project changes", async () => {
    const user = userEvent.setup()
    let resolveGenerate
    generateProjectTrackingLink.mockReturnValue(new Promise((resolve) => {
      resolveGenerate = resolve
    }))
    const view = render(<ProjectTrackingPanel projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Generate tracking link" }))
    readProjectPublicProfile.mockResolvedValue(profile({ project_id: 10, sharing_enabled: false, public_title: null }))
    view.rerender(<ProjectTrackingPanel projectId={10} />)
    resolveGenerate({
      ok: true,
      linkId: "11111111-1111-1111-1111-111111111111",
      expiresAt: "2027-03-27T01:10:00Z",
      trackingToken: TOKEN,
    })
    await waitFor(() => {
      expect(screen.queryByLabelText("One-time tracking URL")).not.toBeInTheDocument()
    })
  })

  it("shows active, expired, and revoked link states from server metadata", async () => {
    readProjectTrackingLinkStatus.mockResolvedValue({ ok: true, links: [activeLink()] })
    const view = render(<ProjectTrackingPanel projectId={9} />)
    expect(await screen.findByText("Current status: Active")).toBeInTheDocument()
    readProjectTrackingLinkStatus.mockResolvedValue({
      ok: true,
      links: [activeLink({ usable: false, expires_at: "2026-01-01T00:00:00Z" })],
    })
    view.rerender(<ProjectTrackingPanel projectId={11} />)
    expect(await screen.findByText("Current status: Expired")).toBeInTheDocument()
    readProjectTrackingLinkStatus.mockResolvedValue({
      ok: true,
      links: [activeLink({ usable: false, revoked_at: "2026-12-27T03:00:00Z" })],
    })
    view.rerender(<ProjectTrackingPanel projectId={12} />)
    expect(await screen.findByText("Current status: Revoked")).toBeInTheDocument()
  })

  it("requires confirmation before rotation and supports cancellation", async () => {
    const user = userEvent.setup()
    readProjectTrackingLinkStatus.mockResolvedValue({ ok: true, links: [activeLink()] })
    render(<ProjectTrackingPanel projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Rotate link" }))
    expect(await screen.findByText("A new link will be generated and must be shared with the intended recipient again.")).toBeInTheDocument()
    expect(screen.getByRole("dialog").contains(document.activeElement)).toBe(true)
    await user.click(screen.getByRole("button", { name: "Cancel" }))
    expect(rotateProjectTrackingLink).not.toHaveBeenCalled()
    await user.click(screen.getByRole("button", { name: "Rotate link" }))
    await user.click(screen.getByRole("button", { name: "Confirm rotate link" }))
    await waitFor(() => {
      expect(rotateProjectTrackingLink).toHaveBeenCalledWith(9, "11111111-1111-1111-1111-111111111111", 90)
    })
  })

  it("requires confirmation before revocation and supports cancellation", async () => {
    const user = userEvent.setup()
    readProjectTrackingLinkStatus.mockResolvedValue({ ok: true, links: [activeLink()] })
    render(<ProjectTrackingPanel projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Revoke link" }))
    expect(await screen.findByText("The existing link will no longer permit subsequent public reads.")).toBeInTheDocument()
    await user.click(screen.getByRole("button", { name: "Cancel" }))
    expect(revokeProjectTrackingLink).not.toHaveBeenCalled()
    await user.click(screen.getByRole("button", { name: "Revoke link" }))
    await user.click(screen.getByRole("button", { name: "Confirm revoke link" }))
    await waitFor(() => {
      expect(revokeProjectTrackingLink).toHaveBeenCalledWith(9, "11111111-1111-1111-1111-111111111111")
    })
  })

  it("keeps the confirmed link identity when rotation reports a stale conflict", async () => {
    const user = userEvent.setup()
    readProjectTrackingLinkStatus.mockResolvedValue({ ok: true, links: [activeLink()] })
    rotateProjectTrackingLink.mockResolvedValue({
      ok: false,
      stale: true,
      kind: "stale",
      message: "The tracking link has changed. Reload and try again.",
    })
    render(<ProjectTrackingPanel projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Rotate link" }))
    await user.click(screen.getByRole("button", { name: "Confirm rotate link" }))
    expect(await screen.findByText("The tracking link has changed. Reload and try again.")).toBeInTheDocument()
    expect(rotateProjectTrackingLink).toHaveBeenCalledTimes(1)
    expect(rotateProjectTrackingLink.mock.calls[0][1]).toBe("11111111-1111-1111-1111-111111111111")
  })

  it("does not retry generation after an uncertain network result", async () => {
    const user = userEvent.setup()
    generateProjectTrackingLink.mockResolvedValue({
      ok: false,
      kind: "network",
      stale: false,
      message: "The tracking request could not reach the server.",
    })
    render(<ProjectTrackingPanel projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Generate tracking link" }))
    expect(await screen.findByText("The result of generating a tracking link is uncertain. Reload the link status before trying again.")).toBeInTheDocument()
    expect(generateProjectTrackingLink).toHaveBeenCalledTimes(1)
  })
})
