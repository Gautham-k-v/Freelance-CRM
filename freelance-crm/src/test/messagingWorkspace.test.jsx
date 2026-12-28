import { render, screen, waitFor } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { beforeEach, describe, expect, it, vi } from "vitest"
import MessagingWorkspace from "../components/messaging/MessagingWorkspace.jsx"

const loadInbox = vi.fn()
const loadMessages = vi.fn()
const sendMessage = vi.fn()
const markConversationRead = vi.fn()
const searchMessaging = vi.fn()
const listDirectCandidates = vi.fn()

vi.mock("../context/AuthContext.jsx", () => ({
  useAuth: () => ({ session: { user: { id: "user-1" } } }),
}))

vi.mock("../lib/portalData.js", () => ({
  refreshUnreadCounts: vi.fn(),
}))

vi.mock("../lib/clipboard.js", () => ({
  copyText: vi.fn(),
}))

vi.mock("../lib/messagingApi.js", async () => {
  const actual = await vi.importActual("../lib/messagingApi.js")
  return {
    ...actual,
    loadInbox: (...args) => loadInbox(...args),
    loadMessages: (...args) => loadMessages(...args),
    sendMessage: (...args) => sendMessage(...args),
    markConversationRead: (...args) => markConversationRead(...args),
    searchMessaging: (...args) => searchMessaging(...args),
    listDirectCandidates: (...args) => listDirectCandidates(...args),
    listConversationParticipants: async () => ({ ok: true, rows: [] }),
    listConversationPresence: async () => ({ ok: true, rows: [] }),
    listMessageAttachments: async () => ({ ok: true, rows: [] }),
    listConversationReceipts: async () => ({ ok: true, rows: [] }),
    subscribeConversation: () => ({ stop() {}, sendTyping() {} }),
    authorizeTyping: async () => true,
    setConversationPreference: vi.fn(async () => ({ ok: true })),
  }
})

describe("messaging workspace", () => {
  beforeEach(() => {
    loadInbox.mockResolvedValue({
      ok: true,
      rows: [{
        conversation_id: "c1",
        kind: "project",
        project_id: 1,
        title: "Example project",
        last_body: "Hello",
        last_at: "2026-12-28T00:00:00Z",
        unread_count: 2,
        archived: false,
        muted: false,
        pinned: false,
      }],
    })
    loadMessages.mockResolvedValue({
      ok: true,
      hasOlder: true,
      rows: [{
        id: "m1",
        author_id: "user-2",
        body: "Hello",
        created_at: "2026-12-28T00:00:00Z",
        source: "project",
      }],
    })
    markConversationRead.mockResolvedValue({ ok: true })
    sendMessage.mockResolvedValue({
      ok: true,
      message: { id: "m2", author_id: "user-1", body: "Reply text", created_at: "2026-12-28T00:01:00Z" },
    })
    searchMessaging.mockResolvedValue({ ok: true, rows: [] })
    listDirectCandidates.mockResolvedValue({ ok: true, rows: [] })
  })

  it("renders the inbox and sends a message", async () => {
    const user = userEvent.setup()
    render(<MessagingWorkspace />)
    expect((await screen.findAllByText("Example project")).length).toBeGreaterThan(0)
    expect(await screen.findByText("Load older messages")).toBeInTheDocument()
    await user.type(screen.getByLabelText("Message"), "Reply text")
    await user.click(screen.getByRole("button", { name: "Send" }))
    await waitFor(() => expect(sendMessage).toHaveBeenCalled())
  })

  it("shows an empty authorized inbox", async () => {
    loadInbox.mockResolvedValue({ ok: true, rows: [] })
    render(<MessagingWorkspace />)
    expect(await screen.findByText("No conversations in this view.")).toBeInTheDocument()
  })
})
