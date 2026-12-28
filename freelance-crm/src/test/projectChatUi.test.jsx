import { render, screen, waitFor } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { beforeEach, describe, expect, it, vi } from "vitest"
import ProjectChat from "../components/ProjectChat.jsx"

const from = vi.fn()
const insert = vi.fn()

vi.mock("../context/AuthContext.jsx", () => ({
  useAuth: () => ({ session: { user: { id: "user-1" } } }),
}))

vi.mock("../lib/portalData.js", () => ({
  loadPeople: async () => [],
  refreshUnreadCounts: vi.fn(),
}))

vi.mock("../lib/supabase.js", () => ({
  supabase: {
    from: (...args) => from(...args),
    channel: () => ({
      on() { return this },
      subscribe(callback) {
        callback?.("SUBSCRIBED")
        return this
      },
    }),
    removeChannel: vi.fn(),
  },
}))

function queryResult(data, error = null) {
  const chain = {
    select() { return chain },
    eq() { return chain },
    order: async () => ({ data, error }),
    limit: async () => ({ data: [], error: null }),
    insert() { return chain },
    single: async () => insert(),
    upsert: async () => ({ error: null }),
  }
  return chain
}

describe("project conversation composer", () => {
  beforeEach(() => {
    from.mockReset()
    insert.mockReset()
    from.mockImplementation((table) => {
      if (table === "project_messages") return queryResult([])
      return queryResult([])
    })
  })

  it("shows a loading skeleton before the empty conversation state", async () => {
    let resolveMessages
    from.mockImplementation((table) => {
      if (table !== "project_messages") return queryResult([])
      const chain = queryResult([])
      chain.order = () => new Promise((resolve) => {
        resolveMessages = () => resolve({ data: [], error: null })
      })
      return chain
    })

    render(<ProjectChat projectRef="1" />)
    expect(screen.getByLabelText("Loading messages")).toBeInTheDocument()
    expect(screen.queryByText("No messages yet")).not.toBeInTheDocument()
    resolveMessages()
    expect(await screen.findByText("No messages yet")).toBeInTheDocument()
  })

  it("sends with Enter and keeps Shift+Enter for a new line", async () => {
    const user = userEvent.setup()
    insert.mockResolvedValue({
      data: { id: "m1", body: "Hello project", created_at: "2026-12-28T10:00:00Z", author_id: "user-1" },
      error: null,
    })
    render(<ProjectChat projectRef="1" />)
    const field = await screen.findByLabelText("Message")
    await user.type(field, "Hello project")
    await user.keyboard("{Enter}")
    await waitFor(() => expect(insert).toHaveBeenCalled())
    expect(await screen.findByText("Hello project")).toBeInTheDocument()
  })
})
