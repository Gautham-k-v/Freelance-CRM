import { useCallback, useEffect, useState } from "react"
import Button from "../Button.jsx"
import {
  admitMeetingParticipant,
  joinMeeting,
  listMeetings,
  listWaitingParticipants,
  rejectMeetingParticipant,
} from "../../lib/meetingApi.js"
import { requestMeetingStart } from "../../lib/meetingEvents.js"

export default function MeetingPanel({ conversation, userId }) {
  const [meetings, setMeetings] = useState([])
  const [waiting, setWaiting] = useState([])
  const [title, setTitle] = useState("")
  const [agenda, setAgenda] = useState("")
  const [start, setStart] = useState("")
  const [end, setEnd] = useState("")
  const [notice, setNotice] = useState("")

  const refresh = useCallback(async () => {
    if (!conversation?.conversation_id) return
    const result = await listMeetings(conversation.conversation_id)
    if (!result.ok) return
    setMeetings(result.meetings)
    const open = result.meetings.find((item) => item.status === "waiting" || item.status === "active")
    if (open) {
      const people = await listWaitingParticipants(open.id)
      setWaiting(people.participants.filter((item) => item.admission_state === "waiting"))
    } else {
      setWaiting([])
    }
  }, [conversation])

  useEffect(() => {
    const handle = window.setTimeout(refresh, 0)
    return () => window.clearTimeout(handle)
  }, [refresh])

  if (!conversation || conversation.kind === "direct") return null

  const open = meetings.find((item) => item.status === "waiting" || item.status === "active")

  return (
    <section className="meeting-panel" aria-label="Meetings">
      <h3>Meetings</h3>
      {notice ? <p role="alert">{notice}</p> : null}
      {open ? (
        <div className="meeting-panel-row">
          <p>{open.title || "Ongoing meeting"} · {open.status}</p>
          <Button
            size="sm"
            onClick={async () => {
              const joined = await joinMeeting(open.id)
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
                meetingId: open.id,
                mediaMode: open.media_mode,
                title: open.title || conversation.title,
                canEnd: open.host_user_id === userId,
              })
            }}
          >
            Join meeting
          </Button>
        </div>
      ) : null}
      {waiting.length > 0 && open?.host_user_id === userId ? (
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
      <form
        className="meeting-schedule"
        onSubmit={async (event) => {
          event.preventDefault()
          const { scheduleMeeting } = await import("../../lib/meetingApi.js")
          const result = await scheduleMeeting({
            conversationId: conversation.conversation_id,
            title,
            agenda,
            start: new Date(start).toISOString(),
            end: new Date(end).toISOString(),
            timeZone: Intl.DateTimeFormat().resolvedOptions().timeZone,
          })
          if (!result.ok) setNotice(result.error)
          else {
            setTitle("")
            setAgenda("")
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
        <Button type="submit" size="sm">Schedule meeting</Button>
      </form>
      <ul className="meeting-history">
        {meetings.map((item) => (
          <li key={item.id}>
            <strong>{item.title || (item.kind === "direct_call" ? "Call" : "Meeting")}</strong>
            <span>{item.status}</span>
            {item.scheduled_start ? <time dateTime={item.scheduled_start}>{new Date(item.scheduled_start).toLocaleString()}</time> : null}
          </li>
        ))}
      </ul>
    </section>
  )
}
