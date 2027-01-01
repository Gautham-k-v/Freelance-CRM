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

function formatWhen(value) {
  return value ? new Date(value).toLocaleString() : ""
}

function durationLabel(start, end) {
  if (!start || !end) return ""
  const seconds = Math.max(0, Math.round((new Date(end) - new Date(start)) / 1000))
  if (seconds < 60) return `${seconds}s`
  return `${Math.round(seconds / 60)} min`
}

function callPresentation(item, userId) {
  const incoming = item.callee_id === userId
  const direction = incoming ? "Incoming" : "Outgoing"
  const media = item.media_mode === "audio" ? "voice" : "video"
  const outcomes = {
    missed: "Missed",
    declined: "Declined",
    cancelled: "Cancelled",
    ended: "Completed",
    busy: "Busy",
    failed: "Failed",
    accepted: "Active",
    ringing: "Ringing",
  }
  return {
    title: `${direction} ${media} call`,
    outcome: outcomes[item.status] || item.status,
    tone: item.status === "missed" || item.status === "declined" ? "is-missed" : item.status === "ended" ? "is-complete" : "",
  }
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
  const [people, setPeople] = useState([])
  const [selectedInvitees, setSelectedInvitees] = useState([])
  const [scheduleOpen, setScheduleOpen] = useState(false)
  const [confirmCancel, setConfirmCancel] = useState("")
  const [loading, setLoading] = useState(true)

  const refresh = useCallback(async () => {
    if (!conversation?.conversation_id) return
    const result = await listMeetings(conversation.conversation_id)
    if (!result.ok) {
      setNotice(result.error || "Meetings could not be loaded.")
      setLoading(false)
      return
    }
    const listed = await listConversationParticipants(conversation.conversation_id)
    const nextPeople = listed.rows || []
    let nextCalls = null
    if (conversation.kind === "direct") {
      const history = await listCallHistory(conversation.conversation_id)
      nextCalls = history.calls
    }
    const open = result.meetings.find((item) => item.status === "waiting" || item.status === "active")
    const scheduledList = result.meetings.filter((item) => item.status === "scheduled")
    let nextWaiting = []
    let nextWaitingSelf = false
    if (open) {
      const waitingPeople = await listWaitingParticipants(open.id)
      nextWaiting = waitingPeople.participants.filter((item) => item.admission_state === "waiting")
      nextWaitingSelf = waitingPeople.participants.some((item) => item.user_id === userId && item.admission_state === "waiting")
    }
    let nextInvitations = []
    if (scheduledList.length > 0) {
      const inviteResults = await Promise.all(scheduledList.map((item) => listMeetingInvitations(item.id)))
      nextInvitations = inviteResults.flatMap((entry) => entry.invitations || [])
    }
    setMeetings(result.meetings)
    setPeople(nextPeople)
    setInvitees(nextPeople.filter((person) => person.user_id !== userId))
    if (nextCalls !== null) setCalls(nextCalls)
    setWaiting(nextWaiting)
    setWaitingSelf(nextWaitingSelf)
    setInvitations(nextInvitations)
    setLoading(false)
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

  function organizerName(hostUserId) {
    if (hostUserId === userId) return "You"
    return people.find((person) => person.user_id === hostUserId)?.full_name || "Organizer"
  }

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
      <div className="meeting-panel-toolbar">
        <h3>{conversation.kind === "direct" ? "Calls" : "Meetings"}</h3>
        {conversation.kind !== "direct" ? (
          <Button size="sm" variant="secondary" onClick={() => setScheduleOpen((value) => !value)}>
            {scheduleOpen ? "Hide schedule form" : "Schedule meeting"}
          </Button>
        ) : null}
      </div>
      {loading ? <p role="status">Loading meetings…</p> : null}
      {notice ? <p role="alert">{notice}</p> : null}
      {open && conversation.kind !== "direct" ? (
        <article className="meeting-card is-active">
          <strong>{open.title || "Ongoing meeting"}</strong>
          <span>{open.status}{open.locked ? " · locked" : ""}</span>
          <Button size="sm" onClick={() => joinOpen(open)}>Join meeting</Button>
        </article>
      ) : null}
      {waitingSelf && open ? (
        <div className="meeting-waiting" role="status" aria-live="polite">
          <h4>Waiting for admission</h4>
          <p>{open.title || conversation.title}</p>
          <p>You will join after the host admits you. Meeting media is not available yet.</p>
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
      {conversation.kind !== "direct" && (scheduleOpen || editingId) ? (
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
              setScheduleOpen(false)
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
          {editingId ? <Button type="button" size="sm" variant="secondary" onClick={() => { setEditingId(""); setScheduleOpen(false) }}>Cancel edit</Button> : null}
        </form>
      ) : null}
      {upcoming.length > 0 ? (
        <ul className="meeting-card-list">
          {upcoming.map((item) => {
            const invitation = invitations.find((entry) => entry.invitee_id === userId && entry.meeting_id === item.id)
            return (
              <li key={item.id}>
                <article className="meeting-card">
                  <strong>{item.title}</strong>
                  <span>Scheduled meeting</span>
                  <span>Organizer {organizerName(item.host_user_id)}</span>
                  {item.scheduled_start ? <time dateTime={item.scheduled_start}>{formatWhen(item.scheduled_start)}</time> : null}
                  {item.scheduled_start && item.scheduled_end ? <span>{durationLabel(item.scheduled_start, item.scheduled_end)}</span> : null}
                  {invitation ? <span>Invitation {invitation.status}</span> : <span>Invitation not required</span>}
                  <div className="meeting-card-actions">
                    <Button size="sm" onClick={() => joinOpen(item)}>Join</Button>
                    {item.host_user_id === userId ? (
                      <>
                        <Button
                          size="sm"
                          variant="secondary"
                          onClick={() => {
                            setEditingId(item.id)
                            setScheduleOpen(true)
                            setTitle(item.title || "")
                            setAgenda(item.agenda || "")
                            setStart(toLocalInput(item.scheduled_start))
                            setEnd(toLocalInput(item.scheduled_end))
                          }}
                        >
                          Edit
                        </Button>
                        {confirmCancel === item.id ? (
                          <>
                            <Button size="sm" variant="danger" onClick={() => cancelMeeting(item.id).then(() => { setConfirmCancel(""); refresh() })}>Confirm cancellation</Button>
                            <Button size="sm" variant="secondary" onClick={() => setConfirmCancel("")}>Keep meeting</Button>
                          </>
                        ) : (
                          <Button size="sm" variant="secondary" onClick={() => setConfirmCancel(item.id)}>Cancel meeting</Button>
                        )}
                      </>
                    ) : null}
                    {invitation?.status === "pending" ? (
                      <>
                        <Button size="sm" onClick={() => respondMeetingInvitation(item.id, true).then(refresh)}>Accept invitation</Button>
                        <Button size="sm" variant="secondary" onClick={() => respondMeetingInvitation(item.id, false).then(refresh)}>Decline invitation</Button>
                      </>
                    ) : null}
                  </div>
                </article>
              </li>
            )
          })}
        </ul>
      ) : conversation.kind !== "direct" && !loading && upcoming.length === 0 && !open ? (
        <p className="chat-empty">No upcoming meetings.</p>
      ) : null}
      <ul className="meeting-card-list">
        {(conversation.kind === "direct" ? calls : history).map((item) => {
          if (conversation.kind === "direct") {
            const presented = callPresentation(item, userId)
            return (
              <li key={item.id}>
                <article className={`meeting-card ${presented.tone}`}>
                  <strong>{presented.title}</strong>
                  <span>{presented.outcome}</span>
                  {item.started_at || item.created_at ? <time dateTime={item.started_at || item.created_at}>{formatWhen(item.started_at || item.created_at)}</time> : null}
                  {item.started_at && item.ended_at ? <span>{durationLabel(item.started_at, item.ended_at)}</span> : null}
                </article>
              </li>
            )
          }
          return (
            <li key={item.id}>
                <article className={`meeting-card ${item.status === "cancelled" ? "is-missed" : "is-complete"}`}>
                  <strong>{item.title || "Meeting"}</strong>
                  <span>{item.status === "cancelled" ? "Cancelled meeting" : "Completed meeting"}</span>
                  <span>Organizer {organizerName(item.host_user_id)}</span>
                  {item.started_at || item.scheduled_start ? <time dateTime={item.started_at || item.scheduled_start}>{formatWhen(item.started_at || item.scheduled_start)}</time> : null}
                  {item.started_at && item.ended_at ? <span>{durationLabel(item.started_at, item.ended_at)}</span> : null}
                </article>
            </li>
          )
        })}
      </ul>
      {conversation.kind === "direct" && !loading && calls.length === 0 ? <p className="chat-empty">No call history yet.</p> : null}
      {conversation.kind !== "direct" && !loading && history.length === 0 ? <p className="chat-empty">No meeting history yet.</p> : null}
    </section>
  )
}
