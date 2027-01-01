import { act, fireEvent, render, screen, waitFor } from "@testing-library/react"
import userEvent from "@testing-library/user-event"
import { MemoryRouter } from "react-router-dom"
import { describe, expect, it, vi } from "vitest"
import MeetingHost from "../components/meetings/MeetingHost.jsx"
import MeetingPanel from "../components/meetings/MeetingPanel.jsx"
import MeetingPrejoin from "../components/meetings/MeetingPrejoin.jsx"

vi.mock("../context/AuthContext.jsx", () => ({
  useAuth: () => ({
    session: { user: { id: "user-1" } },
    profile: { status: "active", role: "client", full_name: "Phase Client" },
  }),
}))

vi.mock("../lib/messagingApi.js", () => ({
  listConversationParticipants: vi.fn(async () => ({
    ok: true,
    rows: [{ user_id: "user-2", full_name: "Phase Caller" }],
  })),
}))

const listMeetings = vi.fn(async () => ({ ok: true, meetings: [] }))
const listMeetingInvitations = vi.fn(async () => ({ ok: true, invitations: [] }))
const listWaitingParticipants = vi.fn(async () => ({ ok: true, participants: [] }))
const listCallHistory = vi.fn(async () => ({ ok: true, calls: [] }))
const acceptDirectCall = vi.fn(async () => ({ ok: true }))
const endDirectCall = vi.fn(async () => ({ ok: true }))

vi.mock("../lib/meetingApi.js", () => ({
  acceptDirectCall: (...args) => acceptDirectCall(...args),
  admitMeetingParticipant: vi.fn(async () => ({ ok: true })),
  cancelDirectCall: vi.fn(async () => ({ ok: true })),
  cancelMeeting: vi.fn(async () => ({ ok: true })),
  cancelMeetingAdmission: vi.fn(async () => ({ ok: true })),
  declineDirectCall: vi.fn(async () => ({ ok: true })),
  endDirectCall: (...args) => endDirectCall(...args),
  endMeetingForEveryone: vi.fn(async () => ({ ok: true })),
  joinMeeting: vi.fn(async () => ({ ok: true })),
  leaveMeeting: vi.fn(async () => ({ ok: true })),
  listCallHistory: (...args) => listCallHistory(...args),
  listMeetingInvitations: (...args) => listMeetingInvitations(...args),
  listMeetings: (...args) => listMeetings(...args),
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
  listWaitingParticipants: (...args) => listWaitingParticipants(...args),
  reconcileMeetingTimeouts: vi.fn(async () => {}),
  rejectMeetingParticipant: vi.fn(async () => ({ ok: true })),
  respondMeetingInvitation: vi.fn(async () => ({ ok: true })),
  scheduleMeeting: vi.fn(async () => ({ ok: true })),
  subscribeCalls: vi.fn(() => () => {}),
  updateScheduledMeeting: vi.fn(async () => ({ ok: true })),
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

  it("resets audio-only mode after cancelling an audio-only prejoin before a subsequent video meeting", async () => {
    const user = userEvent.setup()
    render(
      <MemoryRouter>
        <MeetingHost />
      </MemoryRouter>,
    )
    const audioBtn = await screen.findByRole("button", { name: "Accept audio only" })
    await user.click(audioBtn)
    expect(await screen.findByRole("heading", { name: "Voice call" })).toBeInTheDocument()
    expect(screen.queryByRole("button", { name: /camera/i })).not.toBeInTheDocument()

    await user.click(screen.getByRole("button", { name: "Cancel" }))
    await waitFor(() => expect(endDirectCall).toHaveBeenCalledWith("call-1"))

    act(() => {
      window.dispatchEvent(new CustomEvent("crm-meeting-start", {
        detail: {
          kind: "meeting",
          meetingId: "meet-video-2",
          conversationId: "conv-2",
          mediaMode: "video",
          title: "Design Review",
          canEnd: true,
        },
      }))
    })
    expect(await screen.findByRole("heading", { name: "Design Review" })).toBeInTheDocument()
    expect(screen.getByRole("button", { name: /turn camera/i })).toBeInTheDocument()
  })

  it("forwards selected prejoin microphone and camera device ids to onJoin", async () => {
    const onJoin = vi.fn()
    const stop = vi.fn()
    const origMedia = navigator.mediaDevices
    Object.defineProperty(navigator, "mediaDevices", {
      configurable: true,
      value: {
        getUserMedia: vi.fn(async () => ({
          getTracks: () => [{ stop }],
          getAudioTracks: () => [{ enabled: true, stop }],
        })),
        enumerateDevices: vi.fn(async () => [
          { kind: "audioinput", deviceId: "mic-usb", label: "USB Mic" },
          { kind: "videoinput", deviceId: "cam-hd", label: "HD Camera" },
        ]),
      },
    })
    try {
      const user = userEvent.setup()
      render(
        <MeetingPrejoin
          title="Video standup"
          mediaMode="video"
          audioOnly={false}
          displayName="Phase Client"
          onJoin={onJoin}
          onCancel={vi.fn()}
        />,
      )
      await user.click(screen.getByRole("button", { name: "Start preview" }))
      await screen.findByRole("option", { name: "USB Mic" })
      fireEvent.change(screen.getByLabelText("Microphone"), { target: { value: "mic-usb" } })
      fireEvent.change(screen.getByLabelText("Camera"), { target: { value: "cam-hd" } })
      await user.click(screen.getByRole("button", { name: "Join meeting" }))
      expect(onJoin).toHaveBeenCalledWith(expect.objectContaining({
        audioInputId: "mic-usb",
        videoInputId: "cam-hd",
      }))
    } finally {
      Object.defineProperty(navigator, "mediaDevices", { configurable: true, value: origMedia })
    }
  })

  it("loads invitations for every upcoming scheduled meeting in a conversation", async () => {
    listMeetings.mockResolvedValueOnce({
      ok: true,
      meetings: [
        {
          id: "sched-1",
          status: "scheduled",
          title: "Kickoff Sync",
          host_user_id: "user-2",
          scheduled_start: "2027-01-05T10:00:00Z",
          scheduled_end: "2027-01-05T10:30:00Z",
        },
        {
          id: "sched-2",
          status: "scheduled",
          title: "Milestone Review",
          host_user_id: "user-2",
          scheduled_start: "2027-01-06T10:00:00Z",
          scheduled_end: "2027-01-06T11:00:00Z",
        },
      ],
    })
    listMeetingInvitations.mockImplementation(async (meetingId) => ({
      ok: true,
      invitations: [{ meeting_id: meetingId, invitee_id: "user-1", status: "pending" }],
    }))

    render(
      <MeetingPanel
        conversation={{ conversation_id: "conv-proj", kind: "project", title: "Project Alpha" }}
        userId="user-1"
      />,
    )
    expect(await screen.findByText("Kickoff Sync")).toBeInTheDocument()
    expect(screen.getByText("Milestone Review")).toBeInTheDocument()
    expect(await screen.findAllByRole("button", { name: "Accept invitation" })).toHaveLength(2)
  })
})
