import { render, screen, waitFor } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { beforeEach, describe, expect, it, vi } from "vitest"
import ProjectTrackingContent from "../components/projects/ProjectTrackingContent.jsx"

const readProjectPublicContent = vi.fn()
const publishProjectMilestone = vi.fn()
const unpublishProjectMilestone = vi.fn()
const publishProjectUpdate = vi.fn()
const unpublishProjectUpdate = vi.fn()

vi.mock("../lib/projectTrackingApi.js", async () => {
  const actual = await vi.importActual("../lib/projectTrackingApi.js")
  return {
    ...actual,
    readProjectPublicContent: (...args) => readProjectPublicContent(...args),
    publishProjectMilestone: (...args) => publishProjectMilestone(...args),
    unpublishProjectMilestone: (...args) => unpublishProjectMilestone(...args),
    publishProjectUpdate: (...args) => publishProjectUpdate(...args),
    unpublishProjectUpdate: (...args) => unpublishProjectUpdate(...args),
  }
})

const milestone = {
  item_kind: "milestone",
  item_id: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
  is_public: false,
  public_text: null,
  internal_label: "Internal milestone",
  item_status: "pending",
  item_position: 1,
  created_at: "2026-12-27T01:00:00Z",
}

const update = {
  item_kind: "update",
  item_id: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
  is_public: false,
  public_text: null,
  internal_label: "Internal update body",
  item_status: null,
  item_position: null,
  created_at: "2026-12-27T01:05:00Z",
}

describe("administrator public milestone and update controls", () => {
  beforeEach(() => {
    readProjectPublicContent.mockReset()
    publishProjectMilestone.mockReset()
    unpublishProjectMilestone.mockReset()
    publishProjectUpdate.mockReset()
    unpublishProjectUpdate.mockReset()
    readProjectPublicContent.mockResolvedValue({ ok: true, milestones: [milestone], updates: [update] })
    publishProjectMilestone.mockResolvedValue({ ok: true })
    unpublishProjectMilestone.mockResolvedValue({ ok: true })
    publishProjectUpdate.mockResolvedValue({ ok: true })
    unpublishProjectUpdate.mockResolvedValue({ ok: true })
  })

  it("shows empty states when a project has no milestones or updates", async () => {
    readProjectPublicContent.mockResolvedValue({ ok: true, milestones: [], updates: [] })
    render(<ProjectTrackingContent projectId={9} />)
    expect(await screen.findByText("This project has no milestones to approve for public tracking.")).toBeInTheDocument()
    expect(screen.getByText("This project has no updates to approve for public tracking.")).toBeInTheDocument()
  })

  it("requires a separate public milestone title and does not copy the internal title", async () => {
    const user = userEvent.setup()
    render(<ProjectTrackingContent projectId={9} />)
    expect(await screen.findByText("Internal milestone")).toBeInTheDocument()
    expect(screen.getByLabelText("Public milestone title")).toHaveValue("")
    await user.click(screen.getByRole("button", { name: "Publish milestone" }))
    expect(await screen.findByText("A public milestone title is required.")).toBeInTheDocument()
    expect(publishProjectMilestone).not.toHaveBeenCalled()
  })

  it("publishes and unpublishes a milestone with the confirmed identities", async () => {
    const user = userEvent.setup()
    readProjectPublicContent
      .mockResolvedValueOnce({ ok: true, milestones: [milestone], updates: [update] })
      .mockResolvedValueOnce({
        ok: true,
        milestones: [{ ...milestone, is_public: true, public_text: "Approved milestone" }],
        updates: [update],
      })
      .mockResolvedValue({ ok: true, milestones: [milestone], updates: [update] })
    render(<ProjectTrackingContent projectId={9} />)
    await screen.findByLabelText("Public milestone title")
    await user.type(screen.getByLabelText("Public milestone title"), "Approved milestone")
    await user.click(screen.getByRole("button", { name: "Publish milestone" }))
    await waitFor(() => {
      expect(publishProjectMilestone).toHaveBeenCalledWith(9, milestone.item_id, "Approved milestone")
    })
    await user.click(await screen.findByRole("button", { name: "Unpublish milestone" }))
    await waitFor(() => {
      expect(unpublishProjectMilestone).toHaveBeenCalledWith(9, milestone.item_id)
    })
  })

  it("requires a separate public update body and publishes it as stored text", async () => {
    const user = userEvent.setup()
    render(<ProjectTrackingContent projectId={9} />)
    expect(await screen.findByText("Internal update body")).toBeInTheDocument()
    expect(screen.getByLabelText("Public update")).toHaveValue("")
    await user.click(screen.getByRole("button", { name: "Publish update" }))
    expect(await screen.findByText("A public update is required.")).toBeInTheDocument()
    await user.type(screen.getByLabelText("Public update"), "<b>Approved update</b>")
    await user.click(screen.getByRole("button", { name: "Publish update" }))
    await waitFor(() => {
      expect(publishProjectUpdate).toHaveBeenCalledWith(9, update.item_id, "<b>Approved update</b>")
    })
  })

  it("unpublishes an approved update", async () => {
    const user = userEvent.setup()
    readProjectPublicContent.mockResolvedValue({
      ok: true,
      milestones: [milestone],
      updates: [{ ...update, is_public: true, public_text: "Approved update" }],
    })
    render(<ProjectTrackingContent projectId={9} />)
    await user.click(await screen.findByRole("button", { name: "Unpublish update" }))
    await waitFor(() => {
      expect(unpublishProjectUpdate).toHaveBeenCalledWith(9, update.item_id)
    })
  })
})
