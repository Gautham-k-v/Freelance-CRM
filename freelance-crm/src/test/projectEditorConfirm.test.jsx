import { render, screen, waitFor } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { beforeEach, describe, expect, it, vi } from "vitest"
import ProjectEditor from "../components/projects/ProjectEditor.jsx"

const fetchProjectChoices = vi.fn()
const createProject = vi.fn()
const updateProject = vi.fn()

vi.mock("../lib/projectsApi.js", () => ({
  fetchProjectChoices: (...args) => fetchProjectChoices(...args),
  createProject: (...args) => createProject(...args),
  updateProject: (...args) => updateProject(...args),
}))

const choices = {
  leads: [{ id: 2, name: "sadf", company_name: "docex", client_user_id: "client-1" }],
  clients: [
    { user_id: "client-1", company_name: "Original", profile: { full_name: "Original Client", email: "client@example.invalid" } },
    { user_id: "client-2", company_name: "Other", profile: { full_name: "Other Client", email: "other@example.invalid" } },
  ],
  employers: [],
  ready: true,
  message: "",
  leadListTruncated: false,
}

async function fillCreateForm(user, clientId) {
  await screen.findByLabelText(/Project name/)
  await user.type(screen.getByLabelText(/Project name/), "New site")
  await user.selectOptions(screen.getByLabelText(/Project lead|Lead/), "2")
  await user.type(screen.getByLabelText(/Budget/), "1000")
  await user.selectOptions(screen.getByLabelText(/^Client/), clientId)
}

describe("project editor confirmation", () => {
  beforeEach(() => {
    fetchProjectChoices.mockResolvedValue(choices)
    createProject.mockResolvedValue({ ok: true, id: 21, message: "" })
    updateProject.mockResolvedValue({ ok: true, id: 1, message: "" })
  })

  it("creates the project with the client that was confirmed", async () => {
    const user = userEvent.setup()
    const onSaved = vi.fn()
    render(<ProjectEditor mode="create" onClose={() => {}} onSaved={onSaved} />)
    await fillCreateForm(user, "client-1")
    await user.click(screen.getByRole("button", { name: "Save project" }))
    expect(await screen.findByRole("button", { name: "Confirm and save" })).toBeInTheDocument()
    expect(createProject).not.toHaveBeenCalled()
    await user.click(screen.getByRole("button", { name: "Confirm and save" }))
    await waitFor(() => {
      expect(createProject).toHaveBeenCalledTimes(1)
    })
    expect(createProject.mock.calls[0][0].clientUserId).toBe("client-1")
    expect(onSaved).toHaveBeenCalled()
  })

  it("does not save when client confirmation is cancelled", async () => {
    const user = userEvent.setup()
    render(<ProjectEditor mode="create" onClose={() => {}} onSaved={() => {}} />)
    await fillCreateForm(user, "client-2")
    await user.click(screen.getByRole("button", { name: "Save project" }))
    await user.click(await screen.findByRole("button", { name: "Cancel" }))
    expect(createProject).not.toHaveBeenCalled()
    expect(screen.getByLabelText(/^Client/)).toHaveValue("client-2")
  })

  it("saves an edited project with the client that was confirmed", async () => {
    const user = userEvent.setup()
    const onSaved = vi.fn()
    render(
      <ProjectEditor
        mode="edit"
        project={{
          id: 8,
          name: "Existing site",
          lead_id: 2,
          budget: 1000,
          description: "",
          status: "pending",
          start_date: null,
          deadline: null,
          client_user_id: null,
          employer_user_id: null,
          scope: "",
        }}
        onClose={() => {}}
        onSaved={onSaved}
      />,
    )
    await screen.findByLabelText(/^Client/)
    await user.selectOptions(screen.getByLabelText(/^Client/), "client-1")
    await user.click(screen.getByRole("button", { name: "Save changes" }))
    expect(await screen.findByRole("button", { name: "Confirm and save" })).toBeInTheDocument()
    expect(updateProject).not.toHaveBeenCalled()
    await user.click(screen.getByRole("button", { name: "Confirm and save" }))
    await waitFor(() => {
      expect(updateProject).toHaveBeenCalledTimes(1)
    })
    expect(updateProject.mock.calls[0][1].clientUserId).toBe("client-1")
    expect(onSaved).toHaveBeenCalled()
  })

  it("requires a new confirmation after the selected client changes", async () => {
    const user = userEvent.setup()
    render(<ProjectEditor mode="create" onClose={() => {}} onSaved={() => {}} />)
    await fillCreateForm(user, "client-1")
    await user.click(screen.getByRole("button", { name: "Save project" }))
    await user.click(await screen.findByRole("button", { name: "Cancel" }))
    await user.selectOptions(screen.getByLabelText(/^Client/), "client-2")
    await user.click(screen.getByRole("button", { name: "Save project" }))
    expect(createProject).not.toHaveBeenCalled()
    await user.click(await screen.findByRole("button", { name: "Confirm and save" }))
    await waitFor(() => {
      expect(createProject).toHaveBeenCalledTimes(1)
    })
    expect(createProject.mock.calls[0][0].clientUserId).toBe("client-2")
  })
})
