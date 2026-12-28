import { useEffect, useMemo, useRef, useState } from "react"
import Button from "../Button.jsx"
import {
  admitMeetingParticipant,
  getMeeting,
  issueMeetingToken,
  listWaitingParticipants,
  rejectMeetingParticipant,
  removeMeetingParticipant,
  setMeetingCohost,
  setMeetingLock,
  setMeetingScreenSharePolicy,
  setRaiseHand,
  transferMeetingHost,
} from "../../lib/meetingApi.js"
import { listConversationParticipants } from "../../lib/messagingApi.js"
import MeetingChat from "./MeetingChat.jsx"

function qualityLabel(state, quality) {
  if (state === "reconnecting") return "Reconnecting"
  if (state === "disconnected") return "Disconnected"
  if (state === "failed") return "Failed connection"
  if (state !== "connected") return "Connecting"
  if (quality === "poor" || quality === "lost") return "Poor connection"
  return "Connected"
}

export default function MeetingStage({
  meetingId,
  conversationId,
  mediaMode,
  audioOnly,
  title,
  userId,
  onLeave,
  onEnd,
  canEnd,
}) {
  const localVideoRef = useRef(null)
  const remoteRef = useRef(null)
  const roomRef = useRef(null)
  const [connectionState, setConnectionState] = useState("connecting")
  const [quality, setQuality] = useState("")
  const [muted, setMuted] = useState(false)
  const [cameraOff, setCameraOff] = useState(audioOnly || mediaMode === "audio")
  const [error, setError] = useState("")
  const [sharing, setSharing] = useState(false)
  const [handRaised, setHandRaised] = useState(false)
  const [devices, setDevices] = useState({ audioinput: [], videoinput: [], audiooutput: [] })
  const [selected, setSelected] = useState({ audioinput: "", videoinput: "", audiooutput: "" })
  const [participants, setParticipants] = useState([])
  const [names, setNames] = useState({})
  const [meeting, setMeeting] = useState(null)
  const [activeSpeaker, setActiveSpeaker] = useState("")
  const [stats, setStats] = useState("")
  const [startedAt, setStartedAt] = useState(null)
  const [now, setNow] = useState(() => Date.now())
  const [showChat, setShowChat] = useState(false)
  const sinkSupported = typeof HTMLMediaElement !== "undefined" && "setSinkId" in HTMLMediaElement.prototype

  const status = qualityLabel(connectionState, quality)
  const isHost = meeting?.host_user_id === userId
  const isCohost = meeting?.cohost_user_id === userId
  const canModerate = isHost || isCohost
  const canShare = meeting?.screen_share_policy !== "host_only" || canModerate

  const duration = useMemo(() => {
    if (!startedAt) return "00:00"
    const seconds = Math.max(0, Math.floor((now - new Date(startedAt).getTime()) / 1000))
    const mins = String(Math.floor(seconds / 60)).padStart(2, "0")
    const secs = String(seconds % 60).padStart(2, "0")
    return `${mins}:${secs}`
  }, [now, startedAt])

  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), 1000)
    return () => window.clearInterval(timer)
  }, [])

  useEffect(() => {
    let cancelled = false
    async function loadPeople() {
      const [meetingResult, peopleResult, conversationPeople] = await Promise.all([
        getMeeting(meetingId),
        listWaitingParticipants(meetingId),
        conversationId ? listConversationParticipants(conversationId) : Promise.resolve({ rows: [] }),
      ])
      if (cancelled) return
      if (meetingResult.ok) {
        setMeeting(meetingResult.meeting)
        setStartedAt(meetingResult.meeting?.started_at || meetingResult.meeting?.created_at)
      }
      if (peopleResult.ok) setParticipants(peopleResult.participants)
      const nextNames = {}
      for (const person of conversationPeople.rows || []) {
        nextNames[person.user_id] = person.full_name || person.display_name || "Participant"
      }
      setNames(nextNames)
    }
    loadPeople()
    const timer = window.setInterval(loadPeople, 4000)
    return () => {
      cancelled = true
      window.clearInterval(timer)
    }
  }, [meetingId, conversationId])

  useEffect(() => {
    let cancelled = false
    let room

    async function connect() {
      await Promise.resolve()
      if (cancelled) return
      const issued = await issueMeetingToken(meetingId)
      if (!issued.ok) {
        setError(issued.error)
        setConnectionState("failed")
        return
      }
      const livekit = await import("livekit-client")
      if (cancelled) return
      room = new livekit.Room({ adaptiveStream: true, dynacast: true })
      roomRef.current = room

      room.on(livekit.RoomEvent.ConnectionStateChanged, (state) => {
        setConnectionState(String(state))
      })
      room.on(livekit.RoomEvent.ConnectionQualityChanged, (nextQuality) => {
        setQuality(String(nextQuality || ""))
      })
      room.on(livekit.RoomEvent.Reconnecting, () => setConnectionState("reconnecting"))
      room.on(livekit.RoomEvent.Reconnected, () => setConnectionState("connected"))
      room.on(livekit.RoomEvent.ActiveSpeakersChanged, (speakers) => {
        const identity = speakers[0]?.identity || ""
        setActiveSpeaker(identity)
        remoteRef.current?.querySelectorAll("[data-identity]").forEach((node) => {
          node.classList.toggle("is-active-speaker", Boolean(identity) && node.dataset.identity === identity)
        })
      })
      room.on(livekit.RoomEvent.TrackSubscribed, (track, _publication, participant) => {
        const node = track.attach()
        node.autoplay = true
        node.dataset.identity = participant.identity
        if (track.kind === "video") {
          node.className = track.source === livekit.Track.Source.ScreenShare
            ? "meeting-share-video"
            : "meeting-remote-video"
        }
        remoteRef.current?.appendChild(node)
      })
      room.on(livekit.RoomEvent.TrackUnsubscribed, (track) => {
        track.detach().forEach((node) => node.remove())
      })
      room.on(livekit.RoomEvent.LocalTrackUnpublished, (publication) => {
        if (publication.source === livekit.Track.Source.ScreenShare) setSharing(false)
      })
      room.on(livekit.RoomEvent.Disconnected, () => {
        setConnectionState("disconnected")
      })

      try {
        await room.connect(issued.url, issued.token)
        if (!cancelled) setConnectionState("connected")
        await room.startAudio().catch(() => {})
        if (!audioOnly && mediaMode !== "audio") {
          try {
            await room.localParticipant.setCameraEnabled(true)
            const publication = room.localParticipant.getTrackPublication(livekit.Track.Source.Camera)
            if (publication?.track && localVideoRef.current) {
              publication.track.attach(localVideoRef.current)
            }
          } catch (cameraError) {
            const message = String(cameraError?.message || "")
            setCameraOff(true)
            if (/permission|notallowed/i.test(message)) {
              setError("Camera permission was denied.")
            } else {
              setError("No camera is available.")
            }
          }
        }
        try {
          await Promise.race([
            room.localParticipant.setMicrophoneEnabled(true),
            new Promise((_, reject) => {
              window.setTimeout(() => reject(new Error("microphone-timeout")), 8000)
            }),
          ])
        } catch (microphoneError) {
          const message = String(microphoneError?.message || "")
          setMuted(true)
          if (/permission|notallowed/i.test(message)) {
            setError("Microphone permission was denied.")
          } else if (/timeout/i.test(message)) {
            setError("The microphone did not start.")
          } else {
            setError("No microphone is available.")
          }
        }
        const [audioinput, videoinput, audiooutput] = await Promise.all([
          livekit.Room.getLocalDevices("audioinput").catch(() => []),
          livekit.Room.getLocalDevices("videoinput").catch(() => []),
          livekit.Room.getLocalDevices("audiooutput").catch(() => []),
        ])
        if (!cancelled) {
          setDevices({ audioinput, videoinput, audiooutput })
        }
        setConnectionState("connected")
      } catch (connectError) {
        const message = String(connectError?.message || "")
        if (/permission|notallowed/i.test(message)) {
          setError("Camera or microphone permission was denied.")
        } else if (/notfound|device/i.test(message)) {
          setError("No camera or microphone is available.")
        } else {
          setError("The meeting could not connect.")
        }
        setConnectionState("failed")
      }
    }

    connect()
    return () => {
      cancelled = true
      if (room) {
        room.localParticipant.trackPublications.forEach((publication) => {
          publication.track?.stop()
        })
        room.disconnect()
      }
    }
  }, [meetingId, mediaMode, audioOnly])

  useEffect(() => {
    const room = roomRef.current
    if (!room || connectionState !== "connected") return undefined
    const timer = window.setInterval(async () => {
      try {
        const publication = room.localParticipant.getTrackPublication("microphone")
        const report = await publication?.track?.getRTCStatsReport?.()
        if (!report) return
        let rtt = ""
        let loss = ""
        report.forEach((entry) => {
          if (entry.type === "candidate-pair" && entry.currentRoundTripTime != null) {
            rtt = `${Math.round(entry.currentRoundTripTime * 1000)} ms`
          }
          if (entry.type === "inbound-rtp" && entry.packetsLost != null) {
            loss = `${entry.packetsLost} lost`
          }
        })
        setStats([rtt && `Latency ${rtt}`, loss && `Packet loss ${loss}`].filter(Boolean).join(" · "))
      } catch {
        setStats("")
      }
    }, 5000)
    return () => window.clearInterval(timer)
  }, [connectionState])

  async function toggleMute() {
    const room = roomRef.current
    if (!room) return
    await room.localParticipant.setMicrophoneEnabled(muted)
    setMuted(!muted)
  }

  async function toggleCamera() {
    const room = roomRef.current
    if (!room || mediaMode === "audio") return
    const next = cameraOff
    await room.localParticipant.setCameraEnabled(next)
    setCameraOff(!next)
  }

  async function toggleShare() {
    const room = roomRef.current
    if (!room) return
    try {
      await room.localParticipant.setScreenShareEnabled(!sharing)
      setSharing(!sharing)
    } catch {
      setError("Screen sharing was not started.")
    }
  }

  async function changeDevice(kind, deviceId) {
    const room = roomRef.current
    if (!room || !deviceId) return
    setSelected((current) => ({ ...current, [kind]: deviceId }))
    if (kind === "audiooutput") {
      if (!sinkSupported) return
      document.querySelectorAll(".meeting-stage audio, .meeting-stage video").forEach((node) => {
        node.setSinkId?.(deviceId)
      })
      return
    }
    await room.switchActiveDevice(kind, deviceId)
  }

  return (
    <section className={showChat ? "meeting-stage is-docked has-chat" : "meeting-stage"} aria-label={title || "Meeting"}>
      <header className="meeting-stage-head">
        <div>
          <h2>{title || "Meeting"}</h2>
          <p role="status">{status} · {duration}</p>
          {stats ? <p className="meeting-quality">{stats}</p> : null}
        </div>
        <p className="meeting-quality">{activeSpeaker ? "Active speaker connected" : status}</p>
      </header>
      {error ? <p className="meeting-error" role="alert">{error}</p> : null}
      <div className={`${sharing ? "meeting-canvas is-presenting" : "meeting-canvas"}${activeSpeaker ? " has-active-speaker" : ""}`}>
        <video ref={localVideoRef} className="meeting-local-video" muted playsInline autoPlay aria-label="Your video" />
        <div ref={remoteRef} className="meeting-remote-grid" />
      </div>
      <aside className="meeting-side" aria-label="Participants">
        <h3>Participants</h3>
        <ul>
          {participants.map((person) => (
            <li key={person.user_id}>
              <span>
                {names[person.user_id] || "Participant"}
                {person.participant_role !== "participant" ? ` · ${person.participant_role}` : ""}
                {person.hand_raised ? " · hand raised" : ""}
                {` · ${person.admission_state}`}
              </span>
              {canModerate && person.admission_state === "waiting" ? (
                <span className="meeting-side-actions">
                  <Button size="sm" onClick={() => admitMeetingParticipant(meetingId, person.user_id)}>Admit</Button>
                  <Button size="sm" variant="secondary" onClick={() => rejectMeetingParticipant(meetingId, person.user_id)}>Reject</Button>
                </span>
              ) : null}
              {canModerate && person.user_id !== meeting?.host_user_id && person.admission_state !== "waiting" ? (
                <span className="meeting-side-actions">
                  {isHost ? (
                    <>
                      <Button size="sm" variant="secondary" onClick={() => transferMeetingHost(meetingId, person.user_id)}>Make host</Button>
                      <Button size="sm" variant="secondary" onClick={() => setMeetingCohost(meetingId, person.user_id, person.participant_role !== "cohost")}>
                        {person.participant_role === "cohost" ? "Remove co-host" : "Make co-host"}
                      </Button>
                    </>
                  ) : null}
                  <Button size="sm" variant="danger" onClick={() => removeMeetingParticipant(meetingId, person.user_id)}>Remove</Button>
                </span>
              ) : null}
            </li>
          ))}
        </ul>
      </aside>
      <div className="meeting-controls">
        <Button variant="secondary" onClick={toggleMute} aria-pressed={muted}>{muted ? "Unmute microphone" : "Mute microphone"}</Button>
        {mediaMode !== "audio" ? (
          <Button variant="secondary" onClick={toggleCamera} aria-pressed={!cameraOff}>{cameraOff ? "Turn camera on" : "Turn camera off"}</Button>
        ) : null}
        {canShare ? (
          <Button variant="secondary" onClick={toggleShare}>{sharing ? "Stop sharing" : "Share screen"}</Button>
        ) : (
          <p className="meeting-quality">Screen sharing is limited to the host.</p>
        )}
        <Button
          variant="secondary"
          onClick={async () => {
            const next = !handRaised
            const result = await setRaiseHand(meetingId, next)
            if (result.ok) setHandRaised(next)
          }}
        >
          {handRaised ? "Lower hand" : "Raise hand"}
        </Button>
        <Button variant="secondary" onClick={() => setShowChat((value) => !value)}>{showChat ? "Hide chat" : "Show chat"}</Button>
        {devices.audioinput.length > 0 ? (
          <label>
            Microphone
            <select value={selected.audioinput} onChange={(event) => changeDevice("audioinput", event.target.value)}>
              <option value="">Default microphone</option>
              {devices.audioinput.map((device) => (
                <option key={device.deviceId} value={device.deviceId}>{device.label || "Microphone"}</option>
              ))}
            </select>
          </label>
        ) : null}
        {mediaMode !== "audio" && devices.videoinput.length > 0 ? (
          <label>
            Camera
            <select value={selected.videoinput} onChange={(event) => changeDevice("videoinput", event.target.value)}>
              <option value="">Default camera</option>
              {devices.videoinput.map((device) => (
                <option key={device.deviceId} value={device.deviceId}>{device.label || "Camera"}</option>
              ))}
            </select>
          </label>
        ) : null}
        {sinkSupported && devices.audiooutput.length > 0 ? (
          <label>
            Speaker
            <select value={selected.audiooutput} onChange={(event) => changeDevice("audiooutput", event.target.value)}>
              <option value="">Default speaker</option>
              {devices.audiooutput.map((device) => (
                <option key={device.deviceId} value={device.deviceId}>{device.label || "Speaker"}</option>
              ))}
            </select>
          </label>
        ) : (
          <p className="meeting-quality">Speaker selection is unavailable in this browser.</p>
        )}
        {isHost ? (
          <>
            <Button variant="secondary" onClick={() => setMeetingLock(meetingId, !meeting?.locked)}>
              {meeting?.locked ? "Unlock meeting" : "Lock meeting"}
            </Button>
            <Button
              variant="secondary"
              onClick={() => setMeetingScreenSharePolicy(meetingId, meeting?.screen_share_policy === "everyone" ? "host_only" : "everyone")}
            >
              {meeting?.screen_share_policy === "everyone" ? "Restrict screen sharing" : "Allow screen sharing"}
            </Button>
          </>
        ) : null}
        <Button variant="secondary" onClick={onLeave}>Leave</Button>
        {canEnd || canModerate ? <Button variant="danger" onClick={onEnd}>End meeting</Button> : null}
      </div>
      {showChat ? <MeetingChat conversationId={conversationId} userId={userId} /> : null}
    </section>
  )
}
