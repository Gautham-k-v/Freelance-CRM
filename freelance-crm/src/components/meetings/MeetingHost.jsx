import { lazy, Suspense, useCallback, useEffect, useRef, useState } from "react"
import { useAuth } from "../../context/AuthContext.jsx"
import Button from "../Button.jsx"
import {
  acceptDirectCall,
  cancelDirectCall,
  declineDirectCall,
  endDirectCall,
  endMeetingForEveryone,
  leaveMeeting,
  listOpenCalls,
  reconcileMeetingTimeouts,
  subscribeCalls,
} from "../../lib/meetingApi.js"

const MeetingStage = lazy(() => import("./MeetingStage.jsx"))

export default function MeetingHost() {
  const { session, profile } = useAuth()
  const userId = session?.user?.id
  const [calls, setCalls] = useState([])
  const [active, setActive] = useState(null)
  const [notice, setNotice] = useState("")
  const [audioOnly, setAudioOnly] = useState(false)
  const incomingRef = useRef(null)
  const previousFocus = useRef(null)

  const refresh = useCallback(async () => {
    if (!userId || profile?.status !== "active") {
      setCalls([])
      return
    }
    await reconcileMeetingTimeouts()
    const result = await listOpenCalls()
    setCalls(result.calls)
    const accepted = result.calls.find((call) => call.status === "accepted" && (call.caller_id === userId || call.callee_id === userId))
    if (accepted) {
      setActive({
        kind: "call",
        callId: accepted.id,
        meetingId: accepted.meeting_id,
        conversationId: accepted.conversation_id,
        mediaMode: accepted.media_mode,
        title: accepted.media_mode === "audio" ? "Voice call" : "Video call",
        startedAt: accepted.started_at,
      })
    }
  }, [userId, profile?.status])

  useEffect(() => {
    function onStart(event) {
      const detail = event.detail || {}
      if (detail.meetingId) {
        setActive({
          kind: detail.kind || "meeting",
          meetingId: detail.meetingId,
          conversationId: detail.conversationId || null,
          callId: detail.callId || null,
          mediaMode: detail.mediaMode || "video",
          title: detail.title || "Meeting",
          canEnd: Boolean(detail.canEnd),
        })
      }
    }
    window.addEventListener("crm-meeting-start", onStart)
    return () => window.removeEventListener("crm-meeting-start", onStart)
  }, [])

  useEffect(() => {
    const handle = window.setTimeout(() => {
      refresh()
    }, 0)
    const unsubscribe = subscribeCalls(() => {
      refresh()
    })
    const timer = window.setInterval(refresh, 5000)
    return () => {
      window.clearTimeout(handle)
      unsubscribe()
      window.clearInterval(timer)
    }
  }, [refresh])

  const incoming = calls.find((call) => call.status === "ringing" && call.callee_id === userId)
  const outgoing = calls.find((call) => call.status === "ringing" && call.caller_id === userId)

  useEffect(() => {
    if (incoming) {
      previousFocus.current = document.activeElement
      incomingRef.current?.querySelector("button")?.focus()
      return undefined
    }
    if (previousFocus.current && typeof previousFocus.current.focus === "function") {
      previousFocus.current.focus()
      previousFocus.current = null
    }
    return undefined
  }, [incoming])

  if (!userId || profile?.status !== "active") return null

  async function accept(call, onlyAudio) {
    setAudioOnly(onlyAudio)
    const result = await acceptDirectCall(call.id)
    if (!result.ok) {
      setNotice(result.error)
      return
    }
    setActive({
      kind: "call",
      callId: call.id,
      meetingId: call.meeting_id,
      conversationId: call.conversation_id,
      mediaMode: onlyAudio ? "audio" : call.media_mode,
      title: onlyAudio || call.media_mode === "audio" ? "Voice call" : "Video call",
    })
  }

  async function leaveActive() {
    if (!active) return
    if (active.kind === "call" && active.callId) await endDirectCall(active.callId)
    else if (active.meetingId) await leaveMeeting(active.meetingId)
    setActive(null)
  }

  async function endActive() {
    if (!active) return
    if (active.kind === "call" && active.callId) await endDirectCall(active.callId)
    else if (active.meetingId) await endMeetingForEveryone(active.meetingId)
    setActive(null)
  }

  return (
    <>
      {incoming ? (
        <div
          ref={incomingRef}
          className="incoming-call"
          role="dialog"
          aria-modal="true"
          aria-labelledby="incoming-call-title"
        >
          <h2 id="incoming-call-title">Incoming {incoming.media_mode === "audio" ? "voice" : "video"} call</h2>
          <p>Accept only if you want to start camera or microphone access.</p>
          {notice ? <p role="alert">{notice}</p> : null}
          <div className="meeting-controls">
            <Button onClick={() => accept(incoming, incoming.media_mode === "audio")}>Accept</Button>
            <Button variant="secondary" onClick={() => accept(incoming, true)}>Accept audio only</Button>
            <Button variant="secondary" onClick={() => declineDirectCall(incoming.id).then(refresh)}>Decline</Button>
          </div>
        </div>
      ) : null}
      {outgoing && !incoming ? (
        <div className="incoming-call" role="dialog" aria-modal="true" aria-labelledby="outgoing-call-title">
          <h2 id="outgoing-call-title">Calling…</h2>
          <p>Waiting for the other participant to answer.</p>
          <div className="meeting-controls">
            <Button variant="secondary" onClick={() => cancelDirectCall(outgoing.id).then(refresh)}>Cancel</Button>
          </div>
        </div>
      ) : null}
      {active ? (
        <Suspense fallback={<p>Loading meeting…</p>}>
          <MeetingStage
            meetingId={active.meetingId}
            conversationId={active.conversationId}
            mediaMode={active.mediaMode}
            audioOnly={audioOnly || active.mediaMode === "audio"}
            title={active.title}
            userId={userId}
            canEnd={active.kind !== "call"}
            onLeave={leaveActive}
            onEnd={endActive}
          />
        </Suspense>
      ) : null}
    </>
  )
}
