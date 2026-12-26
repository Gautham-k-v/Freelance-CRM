import { render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { describe, expect, it, vi } from "vitest"
import ProjectForm from "../components/projects/ProjectForm.jsx"
import { emptyProjectForm } from "../lib/projectValidation.js"

const choices = {
  ready: true,
  message: "",
  leadListTruncated: false,
  leads: [{ id: 2, name: "sadf", company_name: "docex", client_user_id: "client-1" }],
  clients: [
    { user_id: "client-1", company_name: "Original", profile: { full_name: "Original Client", email: "client@example.invalid" } },
    { user_id: "client-2", company_name: "Other", profile: { full_name: "Other Client", email: "other@example.invalid" } },
  ],
  employers: [],
}

describe("project form lead-client suggestions", () => {
  it("suggests the converted lead client without selecting it automatically", async () => {
    const user = userEvent.setup()
    const onChange = vi.fn()
    render(
      <ProjectForm
        form={{ ...emptyProjectForm(), leadId: "2", budget: "1000", name: "New site" }}
        errors={{}}
        saving={false}
        choices={choices}
        mode="create"
        submitLabel="Save project"
        onChange={onChange}
        onSubmit={(event) => event.preventDefault()}
        onCancel={() => {}}
      />,
    )

    expect(screen.getByText(/Suggested client from the converted lead/)).toBeInTheDocument()
    expect(screen.getByLabelText("Client")).toHaveValue("")
    await user.click(screen.getByRole("button", { name: "Use suggested client" }))
    expect(onChange).toHaveBeenCalledWith("clientUserId", "client-1")
  })

  it("warns when the selected client differs from the converted lead", () => {
    render(
      <ProjectForm
        form={{ ...emptyProjectForm(), leadId: "2", clientUserId: "client-2", budget: "1000", name: "New site" }}
        errors={{}}
        saving={false}
        choices={choices}
        mode="edit"
        submitLabel="Save changes"
        onChange={() => {}}
        onSubmit={(event) => event.preventDefault()}
        onCancel={() => {}}
      />,
    )

    expect(screen.getByText(/Saving a new mismatch requires confirmation/)).toBeInTheDocument()
    expect(screen.getByText(/Changing the lead does not change the project client/)).toBeInTheDocument()
  })
})
