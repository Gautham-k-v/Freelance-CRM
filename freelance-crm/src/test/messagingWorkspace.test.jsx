import { act, render, screen, waitFor } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { beforeEach, describe, expect, it, vi } from "vitest"
import MessagingWorkspace from "../components/messaging/MessagingWorkspace.jsx"

const loadInbox = vi.fn()
const loadMessages = vi.fn()
const sendMessage = vi.fn()
const markConversationRead = vi.fn()
const searchMessaging = vi.fn()
const listDirectCandidates = vi.fn()
const listMessageAttachments = vi.fn()
const listConversationReceipts = vi.fn()
const downloadMessageAttachment = vi.fn()
const setConversationPreference = vi.fn()
let subscribeHandlers = null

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
    listMessageAttachments: (...args) => listMessageAttachments(...args),
    listConversationReceipts: (...args) => listConversationReceipts(...args),
    downloadMessageAttachment: (...args) => downloadMessageAttachment(...args),
    subscribeConversation: (_conversation, handlers) => {
      subscribeHandlers = handlers
      return { stop() {}, sendTyping() {} }
    },
    authorizeTyping: async () => true,
    setConversationPreference: (...args) => setConversationPreference(...args),
  }
})

describe("messaging workspace", () => {
  beforeEach(() => {
    subscribeHandlers = null
    setConversationPreference.mockReset().mockResolvedValue({ ok: true })
    listMessageAttachments.mockReset().mockResolvedValue({ ok: true, rows: [] })
    listConversationReceipts.mockReset().mockResolvedValue({ ok: true, rows: [] })
    downloadMessageAttachment.mockReset().mockResolvedValue({ ok: true })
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
        presence_hidden: false,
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

  it("refreshes receipts without clearing existing messages", async () => {
    loadMessages.mockResolvedValueOnce({
      ok: true,
      hasOlder: false,
      rows: [{
        id: "m-own",
        author_id: "user-1",
        body: "Own message body",
        created_at: "2026-12-28T00:00:00Z",
        source: "project",
      }],
    })
    render(<MessagingWorkspace />)
    expect(await screen.findByText("Own message body")).toBeInTheDocument()
    await waitFor(() => expect(subscribeHandlers?.onReceipt).toEqual(expect.any(Function)))
    listConversationReceipts.mockResolvedValueOnce({ ok: true, rows: [{ user_id: "user-2" }] })
    await act(async () => {
      subscribeHandlers.onReceipt()
    })
    expect(screen.getByText("Own message body")).toBeInTheDocument()
    expect(await screen.findByText("Read by 1")).toBeInTheDocument()
  })

  it("restores focus to the trigger when closing the composer dialog and toggles presence visibility", async () => {
    const user = userEvent.setup()
    render(<MessagingWorkspace />)
    const trigger = await screen.findByRole("button", { name: "New direct message" })
    await user.click(trigger)
    expect(await screen.findByRole("dialog", { name: "New direct message" })).toBeInTheDocument()
    await user.click(screen.getByRole("button", { name: "Close" }))
    expect(trigger).toHaveFocus()

    const hidePresenceBtn = screen.getByRole("button", { name: "Hide presence" })
    await user.click(hidePresenceBtn)
    await waitFor(() => expect(setConversationPreference).toHaveBeenCalledWith("c1", { presenceHidden: true }))
  })

  it("surfaces attachment download errors cleanly", async () => {
    listMessageAttachments.mockResolvedValue({
      ok: true,
      rows: [{ id: "att-1", project_message_id: "m1", display_name: "spec.pdf" }],
    })
    downloadMessageAttachment.mockResolvedValue({ ok: false, message: "That attachment is no longer available." })
    const user = userEvent.setup()
    render(<MessagingWorkspace />)
    const btn = await screen.findByRole("button", { name: "Download spec.pdf" })
    await user.click(btn)
    const banner = await screen.findByText("That attachment is no longer available.")
    expect(banner).toHaveAttribute("role", "alert")
  })

  it("keeps the revocation alert visible after a held-open conversation is revoked", async () => {
    render(<MessagingWorkspace />)
    expect(await screen.findByText("Hello")).toBeInTheDocument()
    await waitFor(() => expect(subscribeHandlers?.onRevoked).toEqual(expect.any(Function)))
    await act(async () => {
      subscribeHandlers.onRevoked()
    })
    const banner = await screen.findByText("This conversation is no longer available.")
    expect(banner).toHaveAttribute("role", "alert")
  })
})
