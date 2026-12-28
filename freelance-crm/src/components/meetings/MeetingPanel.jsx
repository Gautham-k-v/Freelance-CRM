import { useCallback, useEffect, useState } from "react"
import Button from "../Button.jsx"
import {
  admitMeetingParticipant,
  cancelMeeting,
  cancelMeetingAdmission,
  joinMeeting,
  listCallHistory,
  listMeetingInvitations,
  listMeetings,
  listWaitingParticipants,
  rejectMeetingParticipant,
  respondMeetingInvitation,
  scheduleMeeting,
  updateScheduledMeeting,
} from "../../lib/meetingApi.js"
import { requestMeetingStart } from "../../lib/meetingEvents.js"
import { listConversationParticipants } from "../../lib/messagingApi.js"

function toLocalInput(value) {
  if (!value) return ""
  const date = new Date(value)
  const pad = (part) => String(part).padStart(2, "0")
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())}T${pad(date.getHours())}:${pad(date.getMinutes())}`
}

export default function MeetingPanel({ conversation, userId }) {
  const [meetings, setMeetings] = useState([])
  const [waiting, setWaiting] = useState([])
  const [calls, setCalls] = useState([])
  const [invitations, setInvitations] = useState([])
  const [title, setTitle] = useState("")
  const [agenda, setAgenda] = useState("")
  const [start, setStart] = useState("")
  const [end, setEnd] = useState("")
  const [editingId, setEditingId] = useState("")
  const [notice, setNotice] = useState("")
  const [waitingSelf, setWaitingSelf] = useState(false)
  const [invitees, setInvitees] = useState([])
  const [selectedInvitees, setSelectedInvitees] = useState([])

  const refresh = useCallback(async () => {
    if (!conversation?.conversation_id) return
    const result = await listMeetings(conversation.conversation_id)
    if (!result.ok) return
    setMeetings(result.meetings)
    const people = await listConversationParticipants(conversation.conversation_id)
    setInvitees((people.rows || []).filter((person) => person.user_id !== userId))
    if (conversation.kind === "direct") {
      const history = await listCallHistory(conversation.conversation_id)
      setCalls(history.calls)
    }
    const open = result.meetings.find((item) => item.status === "waiting" || item.status === "active")
    const scheduled = result.meetings.find((item) => item.status === "scheduled")
    if (open) {
      const people = await listWaitingParticipants(open.id)
      setWaiting(people.participants.filter((item) => item.admission_state === "waiting"))
      setWaitingSelf(people.participants.some((item) => item.user_id === userId && item.admission_state === "waiting"))
    } else {
      setWaiting([])
      setWaitingSelf(false)
    }
    if (scheduled) {
      const inviteResult = await listMeetingInvitations(scheduled.id)
      setInvitations(inviteResult.invitations)
    } else {
      setInvitations([])
    }
  }, [conversation, userId])

  useEffect(() => {
    const handle = window.setTimeout(refresh, 0)
    const timer = window.setInterval(refresh, 5000)
    return () => {
      window.clearTimeout(handle)
      window.clearInterval(timer)
    }
  }, [refresh])

  if (!conversation) return null

  const open = meetings.find((item) => item.status === "waiting" || item.status === "active")
  const upcoming = meetings.filter((item) => item.status === "scheduled")
  const history = meetings.filter((item) => item.status === "completed" || item.status === "cancelled")
  const zone = Intl.DateTimeFormat().resolvedOptions().timeZone

  async function joinOpen(meeting) {
    const joined = await joinMeeting(meeting.id)
    if (!joined.ok) {
      setNotice(joined.error)
      return
    }
    if (joined.participant?.admission_state === "waiting") {
      setNotice("Waiting for the host to admit you.")
      refresh()
      return
    }
    requestMeetingStart({
      kind: "meeting",
      meetingId: meeting.id,
      conversationId: conversation.conversation_id,
      mediaMode: meeting.media_mode,
      title: meeting.title || conversation.title,
      canEnd: meeting.host_user_id === userId || meeting.cohost_user_id === userId,
    })
  }

  return (
    <section className="meeting-panel" aria-label="Meetings">
      <h3>{conversation.kind === "direct" ? "Calls" : "Meetings"}</h3>
      {notice ? <p role="alert">{notice}</p> : null}
      {open && conversation.kind !== "direct" ? (
        <div className="meeting-panel-row">
          <p>{open.title || "Ongoing meeting"} · {open.status}{open.locked ? " · locked" : ""}</p>
          <Button size="sm" onClick={() => joinOpen(open)}>Join meeting</Button>
        </div>
      ) : null}
      {waitingSelf && open ? (
        <div className="meeting-panel-row">
          <p>Waiting for host admission.</p>
          <Button size="sm" variant="secondary" onClick={() => cancelMeetingAdmission(open.id).then(refresh)}>Cancel request</Button>
        </div>
      ) : null}
      {waiting.length > 0 && (open?.host_user_id === userId || open?.cohost_user_id === userId) ? (
        <ul className="meeting-waiting-list">
          {waiting.map((person) => (
            <li key={person.user_id}>
              <span>Waiting participant</span>
              <Button size="sm" onClick={() => admitMeetingParticipant(open.id, person.user_id).then(refresh)}>Admit</Button>
              <Button size="sm" variant="secondary" onClick={() => rejectMeetingParticipant(open.id, person.user_id).then(refresh)}>Reject</Button>
            </li>
          ))}
        </ul>
      ) : null}
      {conversation.kind !== "direct" ? (
        <form
          className="meeting-schedule"
          onSubmit={async (event) => {
            event.preventDefault()
            const payload = {
              title,
              agenda,
              start: new Date(start).toISOString(),
              end: new Date(end).toISOString(),
              timeZone: zone,
            }
            const result = editingId
              ? await updateScheduledMeeting({ meetingId: editingId, waitingRoom: true, ...payload })
              : await scheduleMeeting({ conversationId: conversation.conversation_id, inviteeIds: selectedInvitees, ...payload })
            if (!result.ok) setNotice(result.error)
            else {
              setTitle("")
              setAgenda("")
              setStart("")
              setEnd("")
              setEditingId("")
              setNotice(editingId ? "Meeting updated." : "Meeting scheduled.")
              refresh()
            }
          }}
        >
          <label>
            Meeting title
            <input value={title} onChange={(event) => setTitle(event.target.value)} maxLength={80} required />
          </label>
          <label>
            Agenda
            <textarea value={agenda} onChange={(event) => setAgenda(event.target.value)} maxLength={1000} />
          </label>
          <label>
            Start
            <input type="datetime-local" value={start} onChange={(event) => setStart(event.target.value)} required />
          </label>
          <label>
            End
            <input type="datetime-local" value={end} onChange={(event) => setEnd(event.target.value)} required />
          </label>
          <fieldset className="meeting-invitees">
            <legend>Invite participants</legend>
            {invitees.map((person) => (
              <label key={person.user_id}>
                <input
                  type="checkbox"
                  checked={selectedInvitees.includes(person.user_id)}
                  onChange={(event) => {
                    setSelectedInvitees((current) => (
                      event.target.checked
                        ? [...current, person.user_id]
                        : current.filter((id) => id !== person.user_id)
                    ))
                  }}
                />
                {person.full_name || person.display_name || "Participant"}
              </label>
            ))}
          </fieldset>
          <p>Times are saved in UTC and shown in {zone}.</p>
          <Button type="submit" size="sm">{editingId ? "Save meeting" : "Schedule meeting"}</Button>
          {editingId ? <Button type="button" size="sm" variant="secondary" onClick={() => setEditingId("")}>Cancel edit</Button> : null}
        </form>
      ) : null}
      {upcoming.length > 0 ? (
        <ul className="meeting-history">
          {upcoming.map((item) => {
            const invitation = invitations.find((entry) => entry.invitee_id === userId && entry.meeting_id === item.id)
            return (
              <li key={item.id}>
                <strong>{item.title}</strong>
                <span>scheduled</span>
                {item.scheduled_start ? <time dateTime={item.scheduled_start}>{new Date(item.scheduled_start).toLocaleString()}</time> : null}
                <Button size="sm" onClick={() => joinOpen(item)}>Join</Button>
                {item.host_user_id === userId ? (
                  <>
                    <Button
                      size="sm"
                      variant="secondary"
                      onClick={() => {
                        setEditingId(item.id)
                        setTitle(item.title || "")
                        setAgenda(item.agenda || "")
                        setStart(toLocalInput(item.scheduled_start))
                        setEnd(toLocalInput(item.scheduled_end))
                      }}
                    >
                      Edit
                    </Button>
                    <Button size="sm" variant="secondary" onClick={() => cancelMeeting(item.id).then(refresh)}>Cancel meeting</Button>
                  </>
                ) : null}
                {invitation?.status === "pending" ? (
                  <>
                    <Button size="sm" onClick={() => respondMeetingInvitation(item.id, true).then(refresh)}>Accept invitation</Button>
                    <Button size="sm" variant="secondary" onClick={() => respondMeetingInvitation(item.id, false).then(refresh)}>Decline invitation</Button>
                  </>
                ) : null}
              </li>
            )
          })}
        </ul>
      ) : null}
      <ul className="meeting-history">
        {(conversation.kind === "direct" ? calls : history).map((item) => (
          <li key={item.id}>
            <strong>{item.title || (item.media_mode === "audio" ? "Voice call" : item.kind === "direct_call" || item.caller_id ? "Call" : "Meeting")}</strong>
            <span>{item.status}</span>
            {item.started_at && item.ended_at ? (
              <span>{Math.max(0, Math.round((new Date(item.ended_at) - new Date(item.started_at)) / 1000))}s</span>
            ) : null}
            {item.scheduled_start ? <time dateTime={item.scheduled_start}>{new Date(item.scheduled_start).toLocaleString()}</time> : null}
          </li>
        ))}
      </ul>
    </section>
  )
}
