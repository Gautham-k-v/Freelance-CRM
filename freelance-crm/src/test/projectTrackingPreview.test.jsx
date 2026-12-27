import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { beforeEach, describe, expect, it, vi } from "vitest"
import ProjectTrackingPanel from "../components/projects/ProjectTrackingPanel.jsx"

const readProjectPublicProfile = vi.fn()
const readProjectTrackingLinkStatus = vi.fn()
const readProjectPublicContent = vi.fn()
const previewProjectPublicTracking = vi.fn()

vi.mock("../context/AuthContext.jsx", () => ({
  useAuth: () => ({
    session: { user: { id: "admin-1" } },
    profile: { role: "admin", status: "active" },
  }),
}))

vi.mock("../lib/projectTrackingApi.js", async () => {
  const actual = await vi.importActual("../lib/projectTrackingApi.js")
  return {
    ...actual,
    readProjectPublicProfile: (...args) => readProjectPublicProfile(...args),
    readProjectTrackingLinkStatus: (...args) => readProjectTrackingLinkStatus(...args),
    readProjectPublicContent: (...args) => readProjectPublicContent(...args),
    previewProjectPublicTracking: (...args) => previewProjectPublicTracking(...args),
  }
})

describe("administrator public tracking preview", () => {
  beforeEach(() => {
    readProjectPublicProfile.mockResolvedValue({
      ok: true,
      profile: {
        project_id: 9,
        sharing_enabled: true,
        public_title: "Public rebuild",
        public_status: "in_progress",
        show_progress: true,
        show_deadline: false,
        updated_at: "2026-12-27T01:00:00Z",
      },
    })
    readProjectTrackingLinkStatus.mockResolvedValue({ ok: true, links: [] })
    readProjectPublicContent.mockResolvedValue({ ok: true, milestones: [], updates: [] })
    previewProjectPublicTracking.mockReset()
  })

  it("loads the administrator preview from the public projection RPC", async () => {
    const user = userEvent.setup()
    previewProjectPublicTracking.mockResolvedValue({
      ok: true,
      projection: {
        public_title: "Public rebuild",
        public_status: "in_progress",
        progress: null,
        deadline: null,
        milestones: [{ public_title: "Approved milestone", status: "pending" }],
        updates: [{ public_body: "<b>Approved update</b>", created_at: "2026-12-27T01:00:00Z" }],
        last_public_update_at: "2026-12-27T01:00:00Z",
      },
    })
    render(<ProjectTrackingPanel projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Preview public tracking" }))
    expect(await screen.findByText("Administrator preview. This does not enable public access and does not use a tracking token.")).toBeInTheDocument()
    expect(previewProjectPublicTracking).toHaveBeenCalledWith(9)
    expect(screen.getByText("Unknown")).toBeInTheDocument()
    expect(screen.getByText("<b>Approved update</b>")).toBeInTheDocument()
    expect(screen.queryByText("Internal name")).not.toBeInTheDocument()
  })

  it("explains that preview is unavailable while sharing is disabled", async () => {
    const user = userEvent.setup()
    previewProjectPublicTracking.mockResolvedValue({ ok: true, projection: null })
    render(<ProjectTrackingPanel projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Preview public tracking" }))
    expect(await screen.findByText("Preview is available after sharing is enabled with a public title. Configuration drafts stay private while sharing is disabled.")).toBeInTheDocument()
  })

  it("shows a preview error state", async () => {
    const user = userEvent.setup()
    previewProjectPublicTracking.mockResolvedValue({
      ok: false,
      message: "An active administrator is required.",
    })
    render(<ProjectTrackingPanel projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Preview public tracking" }))
    expect(await screen.findByText("An active administrator is required.")).toBeInTheDocument()
  })
})
