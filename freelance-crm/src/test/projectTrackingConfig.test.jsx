import { render, screen, waitFor } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { beforeEach, describe, expect, it, vi } from "vitest"
import ProjectTrackingPanel from "../components/projects/ProjectTrackingPanel.jsx"

const readProjectPublicProfile = vi.fn()
const saveProjectPublicProfile = vi.fn()
const setProjectPublicSharing = vi.fn()
const readProjectTrackingLinkStatus = vi.fn()
const readProjectPublicContent = vi.fn()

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
    saveProjectPublicProfile: (...args) => saveProjectPublicProfile(...args),
    setProjectPublicSharing: (...args) => setProjectPublicSharing(...args),
    readProjectTrackingLinkStatus: (...args) => readProjectTrackingLinkStatus(...args),
    readProjectPublicContent: (...args) => readProjectPublicContent(...args),
  }
})

function profile(overrides = {}) {
  return {
    ok: true,
    profile: {
      project_id: 9,
      sharing_enabled: false,
      public_title: null,
      public_status: null,
      show_progress: false,
      show_deadline: false,
      updated_at: null,
      ...overrides,
    },
  }
}

describe("administrator public tracking configuration", () => {
  beforeEach(() => {
    readProjectPublicProfile.mockReset()
    saveProjectPublicProfile.mockReset()
    setProjectPublicSharing.mockReset()
    readProjectTrackingLinkStatus.mockReset()
    readProjectPublicProfile.mockResolvedValue(profile())
    saveProjectPublicProfile.mockResolvedValue({ ok: true })
    setProjectPublicSharing.mockResolvedValue({ ok: true })
    readProjectTrackingLinkStatus.mockResolvedValue({ ok: true, links: [] })
    readProjectPublicContent.mockResolvedValue({ ok: true, milestones: [], updates: [] })
  })

  it("loads a missing public profile as disabled sharing", async () => {
    render(<ProjectTrackingPanel projectId={9} />)
    expect(await screen.findByText("Sharing is disabled.")).toBeInTheDocument()
    expect(screen.getByLabelText("Public project title")).toHaveValue("")
    expect(screen.getByLabelText("Show progress on the public page")).not.toBeChecked()
    expect(screen.getByLabelText("Show estimated completion date on the public page")).not.toBeChecked()
  })

  it("validates the public title before enabling sharing", async () => {
    const user = userEvent.setup()
    render(<ProjectTrackingPanel projectId={9} />)
    await screen.findByText("Sharing is disabled.")
    await user.click(screen.getByRole("button", { name: "Enable sharing" }))
    expect(await screen.findByText("A public title is required.")).toBeInTheDocument()
    expect(setProjectPublicSharing).not.toHaveBeenCalled()
  })

  it("saves a separate public title and visibility toggles", async () => {
    const user = userEvent.setup()
    readProjectPublicProfile
      .mockResolvedValueOnce(profile())
      .mockResolvedValueOnce(profile({
        public_title: "Client portal rebuild",
        public_status: "in_progress",
        show_progress: true,
        show_deadline: true,
        updated_at: "2026-12-27T01:00:00Z",
      }))
    render(<ProjectTrackingPanel projectId={9} />)
    await screen.findByLabelText("Public project title")
    await user.type(screen.getByLabelText("Public project title"), "Client portal rebuild")
    await user.selectOptions(screen.getByLabelText("Public status"), "in_progress")
    await user.click(screen.getByLabelText("Show progress on the public page"))
    await user.click(screen.getByLabelText("Show estimated completion date on the public page"))
    await user.click(screen.getByRole("button", { name: "Save public configuration" }))
    await waitFor(() => {
      expect(saveProjectPublicProfile).toHaveBeenCalledTimes(1)
    })
    expect(saveProjectPublicProfile.mock.calls[0][1]).toMatchObject({
      publicTitle: "Client portal rebuild",
      publicStatus: "in_progress",
      showProgress: true,
      showDeadline: true,
    })
    expect(await screen.findByText("Public configuration saved.")).toBeInTheDocument()
  })

  it("preserves unsaved input after a recoverable save failure", async () => {
    const user = userEvent.setup()
    saveProjectPublicProfile.mockResolvedValue({
      ok: false,
      stale: false,
      message: "The tracking request could not reach the server.",
    })
    render(<ProjectTrackingPanel projectId={9} />)
    await screen.findByLabelText("Public project title")
    await user.type(screen.getByLabelText("Public project title"), "Draft title")
    await user.click(screen.getByRole("button", { name: "Save public configuration" }))
    expect(await screen.findByText("The tracking request could not reach the server.")).toBeInTheDocument()
    expect(screen.getByLabelText("Public project title")).toHaveValue("Draft title")
  })

  it("enables sharing only after a saved public title", async () => {
    const user = userEvent.setup()
    readProjectPublicProfile
      .mockResolvedValueOnce(profile({ public_title: "Public rebuild", updated_at: "2026-12-27T01:00:00Z" }))
      .mockResolvedValueOnce(profile({
        public_title: "Public rebuild",
        sharing_enabled: true,
        updated_at: "2026-12-27T01:05:00Z",
      }))
    render(<ProjectTrackingPanel projectId={9} />)
    await screen.findByDisplayValue("Public rebuild")
    await user.click(screen.getByRole("button", { name: "Enable sharing" }))
    await waitFor(() => {
      expect(setProjectPublicSharing).toHaveBeenCalledWith(9, true, false)
    })
    expect(await screen.findByText("Sharing is enabled.")).toBeInTheDocument()
  })

  it("requires confirmation before disabling sharing and supports cancellation", async () => {
    const user = userEvent.setup()
    readProjectPublicProfile.mockResolvedValue(profile({
      public_title: "Public rebuild",
      sharing_enabled: true,
      updated_at: "2026-12-27T01:05:00Z",
    }))
    render(<ProjectTrackingPanel projectId={9} />)
    await screen.findByText("Sharing is enabled.")
    await user.click(screen.getByRole("button", { name: "Disable sharing" }))
    expect(await screen.findByText("Re-enabling sharing will not reactivate old links. A new tracking link must be generated.")).toBeInTheDocument()
    await user.click(screen.getByRole("button", { name: "Cancel" }))
    expect(setProjectPublicSharing).not.toHaveBeenCalled()
    await user.click(screen.getByRole("button", { name: "Disable sharing" }))
    await user.click(screen.getByRole("button", { name: "Confirm disable sharing" }))
    await waitFor(() => {
      expect(setProjectPublicSharing).toHaveBeenCalledWith(9, false, true)
    })
  })

  it("keeps the loaded configuration identity after a focus refresh", async () => {
    const user = userEvent.setup()
    readProjectPublicProfile
      .mockResolvedValueOnce(profile({
        public_title: "Public rebuild",
        sharing_enabled: true,
        updated_at: "2026-12-27T01:00:00Z",
      }))
      .mockResolvedValue(profile({
        public_title: "Public rebuild B",
        sharing_enabled: true,
        updated_at: "2026-12-27T01:05:00Z",
      }))
    saveProjectPublicProfile.mockResolvedValue({
      ok: false,
      stale: true,
      message: "The public configuration has changed. Reload and try again.",
    })
    render(<ProjectTrackingPanel projectId={9} />)
    await screen.findByDisplayValue("Public rebuild")
    await user.clear(screen.getByLabelText("Public project title"))
    await user.type(screen.getByLabelText("Public project title"), "Public rebuild A")
    window.dispatchEvent(new Event("focus"))
    await waitFor(() => {
      expect(readProjectPublicProfile).toHaveBeenCalledTimes(2)
    })
    expect(screen.getByLabelText("Public project title")).toHaveValue("Public rebuild A")
    await user.click(screen.getByRole("button", { name: "Save public configuration" }))
    await waitFor(() => {
      expect(saveProjectPublicProfile).toHaveBeenCalledTimes(1)
    })
    expect(saveProjectPublicProfile.mock.calls[0][2]).toBe("2026-12-27T01:00:00Z")
    expect(await screen.findByText("The public configuration has changed. Reload and try again.")).toBeInTheDocument()
    expect(screen.getByLabelText("Public project title")).toHaveValue("Public rebuild A")
  })

  it("does not submit a second save while the first save is pending", async () => {
    const user = userEvent.setup()
    let resolveSave
    saveProjectPublicProfile.mockReturnValue(new Promise((resolve) => {
      resolveSave = resolve
    }))
    render(<ProjectTrackingPanel projectId={9} />)
    await screen.findByLabelText("Public project title")
    await user.type(screen.getByLabelText("Public project title"), "Draft title")
    await user.click(screen.getByRole("button", { name: "Save public configuration" }))
    await user.click(screen.getByRole("button", { name: "Saving…" }))
    expect(saveProjectPublicProfile).toHaveBeenCalledTimes(1)
    resolveSave({ ok: true })
  })
})
