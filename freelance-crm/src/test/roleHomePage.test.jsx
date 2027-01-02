import { cleanup, render, screen } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { MemoryRouter } from "react-router-dom"
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest"
import RoleHomePage from "../pages/RoleHomePage.jsx"

const insertMock = vi.fn()
const toastSuccess = vi.fn()

vi.mock("../lib/crmAccess.js", () => ({
  loadTable: vi.fn(async () => ({
    rows: [
      { id: 101, name: "Alpha Build", status: "in_progress" },
      { id: 202, name: "Beta Build", status: "pending" },
    ],
    message: "",
  })),
  recordTitle: (row) => row.name,
  recordFacts: (row) => [row.status],
}))

vi.mock("../lib/salaryApi.js", () => ({
  fetchMySalaryRecords: vi.fn(async () => ({ rows: [], status: "ready", message: "" })),
}))

vi.mock("../lib/supabase.js", () => ({
  supabase: {
    from: (table) => ({
      insert: (payload) => insertMock(table, payload),
    }),
  },
}))

vi.mock("../context/ToastContext.jsx", () => ({
  useToast: () => ({ success: toastSuccess, error: vi.fn(), info: vi.fn() }),
}))

vi.mock("../components/ProjectTimeline.jsx", () => ({ default: () => <div data-testid="timeline" /> }))
vi.mock("../components/ProjectUpdateForm.jsx", () => ({ ProjectUpdateForm: () => <div data-testid="update-form" /> }))
vi.mock("../components/ProjectChat.jsx", () => ({ default: () => <div data-testid="project-chat" /> }))
vi.mock("../components/projects/ProjectFilesSection.jsx", () => ({ default: () => <div data-testid="project-files" /> }))

describe("RoleHomePage (DEF-17B-01)", () => {
  beforeEach(() => {
    insertMock.mockReset()
    toastSuccess.mockReset()
    insertMock.mockResolvedValue({ error: null })
  })

  afterEach(() => {
    cleanup()
  })

  it("saves task status against the initially selected first project without clicking a card first", async () => {
    const user = userEvent.setup()
    render(
      <MemoryRouter initialEntries={["/work"]}>
        <RoleHomePage />
      </MemoryRouter>,
    )

    await screen.findByText("Alpha Build")
    await user.type(screen.getByLabelText("Note"), "Completed API migration")
    await user.click(screen.getByRole("button", { name: "Save status" }))

    expect(insertMock).toHaveBeenCalledWith("task_updates", {
      project_ref: "101",
      status: "in_progress",
      note: "Completed API migration",
    })
    expect(toastSuccess).toHaveBeenCalledWith("Task status saved.")
  })

  it("saves task status against the URL-requested ?project= parameter", async () => {
    const user = userEvent.setup()
    render(
      <MemoryRouter initialEntries={["/work?project=202"]}>
        <RoleHomePage />
      </MemoryRouter>,
    )

    await screen.findByText("Beta Build")
    await user.selectOptions(screen.getByLabelText("Status"), "done")
    await user.click(screen.getByRole("button", { name: "Save status" }))

    expect(insertMock).toHaveBeenCalledWith("task_updates", {
      project_ref: "202",
      status: "done",
      note: null,
    })
  })
})
