import { render, screen } from "@testing-library/react"
import { MemoryRouter } from "react-router-dom"
import { describe, expect, it, vi } from "vitest"
import MeetingHost from "../components/meetings/MeetingHost.jsx"

vi.mock("../context/AuthContext.jsx", () => ({
  useAuth: () => ({
    session: { user: { id: "user-1" } },
    profile: { status: "active", role: "client" },
  }),
}))

vi.mock("../lib/messagingApi.js", () => ({
  listConversationParticipants: vi.fn(async () => ({
    ok: true,
    rows: [{ user_id: "user-2", full_name: "Phase Caller" }],
  })),
}))

vi.mock("../lib/meetingApi.js", () => ({
  acceptDirectCall: vi.fn(),
  cancelDirectCall: vi.fn(),
  declineDirectCall: vi.fn(),
  endDirectCall: vi.fn(),
  endMeetingForEveryone: vi.fn(),
  leaveMeeting: vi.fn(),
  listOpenCalls: vi.fn(async () => ({
    ok: true,
    calls: [{
      id: "call-1",
      meeting_id: "meet-1",
      conversation_id: "conv-1",
      caller_id: "user-2",
      callee_id: "user-1",
      status: "ringing",
      media_mode: "video",
    }],
  })),
  reconcileMeetingTimeouts: vi.fn(async () => {}),
  subscribeCalls: vi.fn(() => () => {}),
}))

describe("meeting call interface", () => {
  it("shows a dedicated incoming call dialog instead of a toast", async () => {
    render(
      <MemoryRouter>
        <MeetingHost />
      </MemoryRouter>,
    )
    expect(await screen.findByRole("dialog", { name: /incoming video call/i })).toBeInTheDocument()
    expect(screen.getByRole("button", { name: "Accept" })).toBeInTheDocument()
    expect(screen.getByRole("button", { name: "Decline" })).toBeInTheDocument()
    expect(screen.getByRole("button", { name: "Accept audio only" })).toBeInTheDocument()
    expect(await screen.findByText("Phase Caller")).toBeInTheDocument()
  })
})
