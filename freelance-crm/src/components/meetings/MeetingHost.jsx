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
  listCallHistory,
  listOpenCalls,
  reconcileMeetingTimeouts,
  subscribeCalls,
} from "../../lib/meetingApi.js"
import { listConversationParticipants } from "../../lib/messagingApi.js"
import { initials } from "../../utils/format.js"
import MeetingPrejoin from "./MeetingPrejoin.jsx"

const MeetingStage = lazy(() => import("./MeetingStage.jsx"))

function callTitle(mediaMode, audioOnly) {
  return audioOnly || mediaMode === "audio" ? "Voice call" : "Video call"
}

export default function MeetingHost() {
  const { session, profile } = useAuth()
  const userId = session?.user?.id
  const [calls, setCalls] = useState([])
  const [pending, setPending] = useState(null)
  const [active, setActive] = useState(null)
  const [notice, setNotice] = useState("")
  const [audioOnly, setAudioOnly] = useState(false)
  const [peerName, setPeerName] = useState("")
  const incomingRef = useRef(null)
  const previousFocus = useRef(null)
  const outgoingRef = useRef(null)
  const activeRef = useRef(null)
  const pendingRef = useRef(null)
  useEffect(() => {
    activeRef.current = active
    pendingRef.current = pending
  }, [active, pending])

  const refresh = useCallback(async () => {
    if (!userId || profile?.status !== "active") {
      setCalls([])
      return
    }
    await reconcileMeetingTimeouts()
    const result = await listOpenCalls()
    setCalls(result.calls)
    const accepted = result.calls.find((call) => call.status === "accepted" && (call.caller_id === userId || call.callee_id === userId))
    if (accepted && !activeRef.current && !pendingRef.current) {
      setPending({
        kind: "call",
        callId: accepted.id,
        meetingId: accepted.meeting_id,
        conversationId: accepted.conversation_id,
        mediaMode: accepted.media_mode,
        title: callTitle(accepted.media_mode, accepted.media_mode === "audio"),
        startedAt: accepted.started_at,
      })
    }
    const previousOutgoing = outgoingRef.current
    const ringingOut = result.calls.find((call) => call.status === "ringing" && call.caller_id === userId)
    if (previousOutgoing && !ringingOut && !accepted) {
      const history = await listCallHistory(previousOutgoing.conversation_id)
      const ended = (history.calls || []).find((call) => call.id === previousOutgoing.id)
      if (ended?.status === "busy") setNotice("The other participant is busy.")
      else if (ended?.status === "declined") setNotice("The call was declined.")
      else if (ended?.status === "missed") setNotice("The call was missed.")
      else if (ended?.status === "cancelled") setNotice("The call was cancelled.")
      else if (ended?.status === "failed") setNotice("The call timed out.")
    }
    outgoingRef.current = ringingOut || null
  }, [userId, profile?.status])

  useEffect(() => {
    function onStart(event) {
      const detail = event.detail || {}
      if (detail.meetingId) {
        setAudioOnly(detail.mediaMode === "audio")
        setPending({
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
    const conversationId = incoming?.conversation_id || outgoing?.conversation_id
    const peerId = incoming ? incoming.caller_id : outgoing?.callee_id
    if (!conversationId || !peerId) return undefined
    let cancelled = false
    listConversationParticipants(conversationId).then((result) => {
      if (cancelled) return
      const person = (result.rows || []).find((row) => row.user_id === peerId)
      setPeerName(person?.full_name || "Participant")
    }).catch(() => {
      if (!cancelled) setPeerName("Participant")
    })
    return () => {
      cancelled = true
    }
  }, [incoming, outgoing])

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
      setAudioOnly(false)
      setNotice(result.error)
      return
    }
    setPending({
      kind: "call",
      callId: call.id,
      meetingId: call.meeting_id,
      conversationId: call.conversation_id,
      mediaMode: onlyAudio ? "audio" : call.media_mode,
      title: callTitle(call.media_mode, onlyAudio),
    })
  }

  async function leaveActive() {
    if (!active) return
    if (active.kind === "call" && active.callId) await endDirectCall(active.callId)
    else if (active.meetingId) await leaveMeeting(active.meetingId)
    setActive(null)
    setAudioOnly(false)
  }

  async function endActive() {
    if (!active) return
    if (active.kind === "call" && active.callId) await endDirectCall(active.callId)
    else if (active.meetingId) await endMeetingForEveryone(active.meetingId)
    setActive(null)
    setAudioOnly(false)
  }

  async function cancelPending() {
    if (!pending) return
    if (pending.kind === "call" && pending.callId) await endDirectCall(pending.callId)
    else if (pending.meetingId) await leaveMeeting(pending.meetingId)
    setPending(null)
    setAudioOnly(false)
  }

  return (
    <>
      {notice ? <p className="meeting-call-notice" role="status">{notice}</p> : null}
      {incoming ? (
        <div
          ref={incomingRef}
          className="incoming-call"
          role="dialog"
          aria-modal="true"
          aria-labelledby="incoming-call-title"
        >
          <div className="incoming-call-identity">
            <span className="avatar lg" aria-hidden="true">{initials(peerName || "Caller")}</span>
            <div>
              <h2 id="incoming-call-title">Incoming {incoming.media_mode === "audio" ? "voice" : "video"} call</h2>
              <p>{peerName || "Authorized participant"}</p>
              <p>{incoming.media_mode === "audio" ? "Voice call" : "Video call"}</p>
            </div>
          </div>
          <p>Accept only if you want to start camera or microphone access.</p>
          <p className="sr-only" role="status">Incoming call ringing</p>
          {notice ? <p role="alert">{notice}</p> : null}
          <div className="meeting-controls">
            <Button onClick={() => accept(incoming, incoming.media_mode === "audio")}>Accept</Button>
            <Button variant="secondary" onClick={() => accept(incoming, true)}>Accept audio only</Button>
            <Button variant="danger" onClick={() => declineDirectCall(incoming.id).then(refresh)}>Decline</Button>
          </div>
        </div>
      ) : null}
      {outgoing && !incoming ? (
        <div className="incoming-call" role="dialog" aria-modal="true" aria-labelledby="outgoing-call-title">
          <div className="incoming-call-identity">
            <span className="avatar lg" aria-hidden="true">{initials(peerName || "Participant")}</span>
            <div>
              <h2 id="outgoing-call-title">Calling {peerName || "participant"}…</h2>
              <p>{outgoing.media_mode === "audio" ? "Voice call" : "Video call"} · Ringing</p>
            </div>
          </div>
          <div className="meeting-controls">
            <Button variant="secondary" onClick={() => cancelDirectCall(outgoing.id).then(refresh)}>Cancel</Button>
          </div>
        </div>
      ) : null}
      {pending && !active ? (
        <MeetingPrejoin
          title={pending.title}
          mediaMode={pending.mediaMode}
          audioOnly={audioOnly || pending.mediaMode === "audio"}
          displayName={profile?.full_name || "You"}
          onJoin={(choices) => {
            setAudioOnly(Boolean(choices.audioOnly) || audioOnly)
            setActive({
              ...pending,
              startMuted: choices.startMuted,
              startCameraOff: choices.startCameraOff,
              audioInputId: choices.audioInputId || "",
              videoInputId: choices.videoInputId || "",
            })
            setPending(null)
          }}
          onCancel={cancelPending}
        />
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
            startMuted={Boolean(active.startMuted)}
            startCameraOff={Boolean(active.startCameraOff)}
            initialAudioInputId={active.audioInputId || ""}
            initialVideoInputId={active.videoInputId || ""}
            onLeave={leaveActive}
            onEnd={endActive}
          />
        </Suspense>
      ) : null}
    </>
  )
}
