import { useEffect, useMemo, useRef, useState } from "react"
import Button from "../Button.jsx"
import Modal from "../Modal.jsx"
import {
  IconCamera,
  IconCameraOff,
  IconHand,
  IconMessages,
  IconMic,
  IconMicOff,
  IconMore,
  IconPhoneOff,
  IconScreenShare,
  IconSettings,
  IconUsers,
} from "../icons.jsx"
import {
  admitMeetingParticipant,
  getMeeting,
  issueMeetingToken,
  listMeetingParticipantLabels,
  listWaitingParticipants,
  rejectMeetingParticipant,
  removeMeetingParticipant,
  setMeetingCohost,
  setMeetingLock,
  setMeetingScreenSharePolicy,
  setRaiseHand,
  transferMeetingHost,
} from "../../lib/meetingApi.js"
import { initials } from "../../utils/format.js"
import MeetingChat from "./MeetingChat.jsx"

function qualityLabel(state, quality) {
  if (state === "reconnecting") return "Reconnecting"
  if (state === "disconnected") return "Disconnected"
  if (state === "failed") return "Failed connection"
  if (state !== "connected") return "Connecting"
  if (quality === "poor" || quality === "lost") return "Poor connection"
  return "Connected"
}

function TrackVideo({ track, className, label, muted = false }) {
  const ref = useRef(null)
  useEffect(() => {
    const node = ref.current
    if (!track || !node) return undefined
    track.attach(node)
    return () => {
      track.detach(node)
    }
  }, [track])
  return <video ref={ref} className={className} muted={muted} playsInline autoPlay aria-label={label} />
}

function collectPeople(room, livekit) {
  if (!room) return []
  const local = room.localParticipant
  const remotes = [...room.remoteParticipants.values()]
  return [local, ...remotes].map((participant) => {
    const camera = participant.getTrackPublication(livekit.Track.Source.Camera)
    const microphone = participant.getTrackPublication(livekit.Track.Source.Microphone)
    const screen = participant.getTrackPublication(livekit.Track.Source.ScreenShare)
    return {
      identity: participant.identity,
      isLocal: participant === local,
      cameraTrack: camera?.track || null,
      screenTrack: screen?.track || null,
      cameraOn: Boolean(camera?.track) && !camera?.isMuted,
      micOn: Boolean(microphone) && !microphone.isMuted,
      sharing: Boolean(screen?.track) && !screen?.isMuted,
    }
  })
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
  startMuted = false,
  startCameraOff = false,
  initialAudioInputId = "",
  initialVideoInputId = "",
}) {
  const audioSinkRef = useRef(null)
  const audioOutputRef = useRef("")
  const roomRef = useRef(null)
  const livekitRef = useRef(null)
  const [connectionState, setConnectionState] = useState("connecting")
  const [quality, setQuality] = useState("")
  const [muted, setMuted] = useState(startMuted)
  const [cameraOff, setCameraOff] = useState(audioOnly || mediaMode === "audio" || startCameraOff)
  const [error, setError] = useState("")
  const [sharing, setSharing] = useState(false)
  const [handRaised, setHandRaised] = useState(false)
  const [devices, setDevices] = useState({ audioinput: [], videoinput: [], audiooutput: [] })
  const [selected, setSelected] = useState({
    audioinput: initialAudioInputId || "",
    videoinput: initialVideoInputId || "",
    audiooutput: "",
  })
  const [participants, setParticipants] = useState([])
  const [labels, setLabels] = useState([])
  const [meeting, setMeeting] = useState(null)
  const [activeSpeaker, setActiveSpeaker] = useState("")
  const [stats, setStats] = useState("")
  const [startedAt, setStartedAt] = useState(null)
  const [now, setNow] = useState(() => Date.now())
  const [showChat, setShowChat] = useState(false)
  const [showPeople, setShowPeople] = useState(false)
  const [peopleClosed, setPeopleClosed] = useState(false)
  const [showSettings, setShowSettings] = useState(false)
  const [showMore, setShowMore] = useState(false)
  const [confirmEnd, setConfirmEnd] = useState(false)
  const [mediaPeople, setMediaPeople] = useState([])
  const [chatCount, setChatCount] = useState(0)
  const [seenChatCount, setSeenChatCount] = useState(0)
  const loadPeopleRef = useRef(async () => {})
  const sinkSupported = typeof HTMLMediaElement !== "undefined" && "setSinkId" in HTMLMediaElement.prototype

  const status = qualityLabel(connectionState, quality)
  const isHost = meeting?.host_user_id === userId
  const isCohost = meeting?.cohost_user_id === userId
  const canModerate = isHost || isCohost
  const canShare = mediaMode !== "audio" && (meeting?.screen_share_policy !== "host_only" || canModerate)
  const labelByIdentity = useMemo(() => {
    const next = {}
    for (const person of labels) {
      if (person.livekit_identity) next[person.livekit_identity] = person
    }
    return next
  }, [labels])
  const admittedCount = participants.filter((person) => person.admission_state === "admitted").length
  const waiting = participants.filter((person) => person.admission_state === "waiting")
  const presenter = mediaPeople.find((person) => person.sharing && person.screenTrack)
  const unreadChat = !showChat && chatCount > seenChatCount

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

  const peopleOpen = showPeople || (waiting.length > 0 && canModerate && !peopleClosed)

  useEffect(() => {
    let cancelled = false
    async function loadPeople() {
      const [meetingResult, peopleResult, labelResult] = await Promise.all([
        getMeeting(meetingId),
        listWaitingParticipants(meetingId),
        listMeetingParticipantLabels(meetingId),
      ])
      if (cancelled) return
      if (meetingResult.ok) {
        setMeeting(meetingResult.meeting)
        setStartedAt(meetingResult.meeting?.started_at || meetingResult.meeting?.created_at)
      }
      if (peopleResult.ok) setParticipants(peopleResult.participants)
      if (labelResult.ok) setLabels(labelResult.participants)
    }
    loadPeopleRef.current = loadPeople
    loadPeople()
    const timer = window.setInterval(loadPeople, 2000)
    return () => {
      cancelled = true
      window.clearInterval(timer)
    }
  }, [meetingId])

  useEffect(() => {
    let cancelled = false
    let room

    function refreshMedia() {
      if (!room || !livekitRef.current) return
      setMediaPeople(collectPeople(room, livekitRef.current))
    }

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
      livekitRef.current = livekit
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
        setActiveSpeaker(speakers[0]?.identity || "")
      })
      room.on(livekit.RoomEvent.TrackSubscribed, (track, _publication, participant) => {
        if (track.kind === "audio") {
          const node = track.attach()
          node.autoplay = true
          node.dataset.identity = participant.identity
          if (sinkSupported && audioOutputRef.current) {
            node.setSinkId?.(audioOutputRef.current)?.catch?.(() => {})
          }
          audioSinkRef.current?.appendChild(node)
        }
        refreshMedia()
      })
      room.on(livekit.RoomEvent.TrackUnsubscribed, (track) => {
        track.detach().forEach((node) => node.remove())
        refreshMedia()
      })
      room.on(livekit.RoomEvent.TrackMuted, refreshMedia)
      room.on(livekit.RoomEvent.TrackUnmuted, refreshMedia)
      room.on(livekit.RoomEvent.TrackPublished, refreshMedia)
      room.on(livekit.RoomEvent.TrackUnpublished, refreshMedia)
      room.on(livekit.RoomEvent.ParticipantConnected, () => {
        refreshMedia()
        loadPeopleRef.current()
      })
      room.on(livekit.RoomEvent.ParticipantDisconnected, () => {
        refreshMedia()
        loadPeopleRef.current()
      })
      room.on(livekit.RoomEvent.LocalTrackPublished, refreshMedia)
      room.on(livekit.RoomEvent.LocalTrackUnpublished, (publication) => {
        if (publication.source === livekit.Track.Source.ScreenShare) setSharing(false)
        refreshMedia()
      })
      room.on(livekit.RoomEvent.Disconnected, () => {
        setConnectionState("disconnected")
      })

      try {
        await room.connect(issued.url, issued.token)
        if (cancelled || room.state === "disconnected") {
          room.disconnect()
          if (!cancelled) setConnectionState("disconnected")
          return
        }
        setConnectionState(String(room.state || "connected"))
        await room.startAudio().catch(() => {})
        if (cancelled || room.state === "disconnected") {
          room.disconnect()
          if (!cancelled) setConnectionState("disconnected")
          return
        }
        if (!audioOnly && mediaMode !== "audio" && !startCameraOff) {
          try {
            await room.localParticipant.setCameraEnabled(
              true,
              initialVideoInputId ? { deviceId: initialVideoInputId } : undefined,
            )
            if (cancelled || room.state === "disconnected") {
              room.localParticipant.trackPublications.forEach((publication) => publication.track?.stop())
              room.disconnect()
              if (!cancelled) setConnectionState("disconnected")
              return
            }
          } catch (cameraError) {
            const message = String(cameraError?.message || "")
            if (!cancelled) {
              setCameraOff(true)
              if (/permission|notallowed/i.test(message)) {
                setError("Camera permission was denied.")
              } else {
                setError("No camera is available.")
              }
            }
          }
        }
        if (!startMuted) {
          try {
            await Promise.race([
              room.localParticipant.setMicrophoneEnabled(
                true,
                initialAudioInputId ? { deviceId: initialAudioInputId } : undefined,
              ),
              new Promise((_, reject) => {
                window.setTimeout(() => reject(new Error("microphone-timeout")), 8000)
              }),
            ])
            if (cancelled || room.state === "disconnected") {
              room.localParticipant.trackPublications.forEach((publication) => publication.track?.stop())
              room.disconnect()
              if (!cancelled) setConnectionState("disconnected")
              return
            }
          } catch (microphoneError) {
            const message = String(microphoneError?.message || "")
            if (!cancelled) {
              setMuted(true)
              if (/permission|notallowed/i.test(message)) {
                setError("Microphone permission was denied.")
              } else if (/timeout/i.test(message)) {
                setError("The microphone did not start.")
              } else {
                setError("No microphone is available.")
              }
            }
          }
        } else {
          await room.localParticipant.setMicrophoneEnabled(false).catch(() => {})
        }
        const [audioinput, videoinput, audiooutput] = await Promise.all([
          livekit.Room.getLocalDevices("audioinput").catch(() => []),
          livekit.Room.getLocalDevices("videoinput").catch(() => []),
          livekit.Room.getLocalDevices("audiooutput").catch(() => []),
        ])
        if (!cancelled) {
          setDevices({ audioinput, videoinput, audiooutput })
          refreshMedia()
          setConnectionState(String(room.state || "disconnected"))
        }
      } catch (connectError) {
        if (cancelled) return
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
    const sinkNode = audioSinkRef.current
    return () => {
      cancelled = true
      if (room) {
        room.localParticipant.trackPublications.forEach((publication) => {
          publication.track?.stop()
        })
        room.disconnect()
      }
      if (sinkNode) {
        while (sinkNode.firstChild) sinkNode.firstChild.remove()
      }
    }
  }, [meetingId, mediaMode, audioOnly, startMuted, startCameraOff, initialAudioInputId, initialVideoInputId, sinkSupported])

  useEffect(() => {
    if (connectionState !== "connected") return undefined
    const mediaTimer = window.setInterval(() => {
      if (roomRef.current && livekitRef.current) {
        setMediaPeople(collectPeople(roomRef.current, livekitRef.current))
      }
    }, 1000)
    listMeetingParticipantLabels(meetingId).then((result) => {
      if (result.ok) setLabels(result.participants)
    })
    return () => window.clearInterval(mediaTimer)
  }, [connectionState, meetingId])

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
    const enable = muted
    try {
      await room.localParticipant.setMicrophoneEnabled(
        enable,
        enable && selected.audioinput ? { deviceId: selected.audioinput } : undefined,
      )
      setMuted(!enable)
      setError("")
    } catch (microphoneError) {
      const message = String(microphoneError?.message || "")
      if (/permission|notallowed/i.test(message)) {
        setError("Microphone permission was denied.")
      } else {
        setError("No microphone is available.")
      }
    }
    if (livekitRef.current) setMediaPeople(collectPeople(room, livekitRef.current))
  }

  async function toggleCamera() {
    const room = roomRef.current
    if (!room || mediaMode === "audio") return
    const next = cameraOff
    try {
      await room.localParticipant.setCameraEnabled(
        next,
        next && selected.videoinput ? { deviceId: selected.videoinput } : undefined,
      )
      setCameraOff(!next)
      setError("")
    } catch (cameraError) {
      const message = String(cameraError?.message || "")
      if (/permission|notallowed/i.test(message)) {
        setError("Camera permission was denied.")
      } else {
        setError("No camera is available.")
      }
    }
    if (livekitRef.current) setMediaPeople(collectPeople(room, livekitRef.current))
  }

  async function toggleShare() {
    const room = roomRef.current
    if (!room) return
    try {
      await room.localParticipant.setScreenShareEnabled(!sharing)
      setSharing(!sharing)
      setError("")
    } catch {
      setError("Screen sharing was not started.")
    }
  }

  async function changeDevice(kind, deviceId) {
    const room = roomRef.current
    if (!room) return
    setSelected((current) => ({ ...current, [kind]: deviceId }))
    if (kind === "audiooutput") {
      audioOutputRef.current = deviceId
      if (!sinkSupported || !deviceId) return
      try {
        await Promise.all(
          Array.from(document.querySelectorAll(".meeting-stage audio, .meeting-stage video")).map((node) => (
            node.setSinkId ? node.setSinkId(deviceId) : Promise.resolve()
          )),
        )
        setError("")
      } catch {
        setError("The selected speaker could not be activated.")
      }
      return
    }
    if (!deviceId) return
    try {
      await room.switchActiveDevice(kind, deviceId)
      setError("")
    } catch {
      setError("The selected device could not be activated.")
    }
  }

  function personName(identity, isLocal) {
    if (isLocal) return labelByIdentity[identity]?.full_name || "You"
    return labelByIdentity[identity]?.full_name || "Participant"
  }

  const stageClass = [
    "meeting-stage",
    showChat || peopleOpen ? "has-side" : "",
    showChat && peopleOpen ? "has-both" : "",
    presenter ? "is-presenting" : "",
  ].filter(Boolean).join(" ")

  return (
    <section className={stageClass} aria-label={title || "Meeting"}>
      <header className="meeting-stage-head">
        <div>
          <h2>{title || "Meeting"}</h2>
          <p role="status">{status} · {duration} · {admittedCount} {admittedCount === 1 ? "participant" : "participants"}</p>
          {stats ? <p className="meeting-quality">{stats}</p> : null}
        </div>
        <p className="meeting-quality">{quality === "poor" || quality === "lost" ? "Poor connection" : status}</p>
      </header>
      <p className="meeting-error" role={error ? "alert" : undefined}>{error || ""}</p>
      <div className="meeting-canvas">
        {presenter ? (
          <div className="meeting-presenter">
            <div className="meeting-presenter-main">
              <TrackVideo track={presenter.screenTrack} className="meeting-share-video" label="Shared screen" />
              <p className="meeting-presenter-label">
                {personName(presenter.identity, presenter.isLocal)} is sharing
                {presenter.isLocal ? (
                  <Button size="sm" variant="secondary" onClick={toggleShare}>Stop sharing</Button>
                ) : null}
              </p>
            </div>
            <div className="meeting-thumb-strip">
              {mediaPeople.map((person) => (
                <article
                  key={person.identity}
                  className={person.identity === activeSpeaker ? "meeting-tile is-active-speaker" : "meeting-tile"}
                >
                  {person.cameraOn && person.cameraTrack ? (
                    <TrackVideo track={person.cameraTrack} className="meeting-tile-video" label={personName(person.identity, person.isLocal)} muted={person.isLocal} />
                  ) : (
                    <div className="meeting-avatar-fallback">{initials(personName(person.identity, person.isLocal))}</div>
                  )}
                  <p>{personName(person.identity, person.isLocal)}</p>
                </article>
              ))}
            </div>
          </div>
        ) : (
          <div className="meeting-grid" data-count={Math.min(8, Math.max(1, mediaPeople.length || 1))}>
            {(mediaPeople.length > 0 ? mediaPeople : [{ identity: "local", isLocal: true, cameraOn: false }]).map((person) => {
              const name = personName(person.identity, person.isLocal)
              const label = labelByIdentity[person.identity]
              return (
                <article
                  key={person.identity}
                  data-identity={person.identity}
                  className={person.identity === activeSpeaker ? "meeting-tile is-active-speaker" : "meeting-tile"}
                >
                  {person.cameraOn && person.cameraTrack && mediaMode !== "audio" ? (
                    <TrackVideo
                      track={person.cameraTrack}
                      className="meeting-tile-video"
                      label={person.isLocal ? "Your video" : `${name} video`}
                      muted={person.isLocal}
                    />
                  ) : (
                    <div className="meeting-avatar-fallback" aria-hidden="true">{initials(name)}</div>
                  )}
                  <footer className="meeting-tile-meta">
                    <strong>{name}{person.isLocal && name !== "You" ? " (you)" : ""}</strong>
                    <span>
                      {label?.participant_role === "host" || label?.participant_role === "cohost" ? `${label.participant_role} · ` : ""}
                      {person.micOn ? "Microphone on" : "Microphone off"}
                      {" · "}
                      {person.cameraOn ? "Camera on" : "Camera off"}
                      {label?.hand_raised ? " · Hand raised" : ""}
                    </span>
                  </footer>
                </article>
              )
            })}
          </div>
        )}
        <div ref={audioSinkRef} className="meeting-audio-sink" hidden />
      </div>
      {peopleOpen ? (
        <section className="meeting-side" aria-label="Participants">
          <header className="meeting-panel-head">
            <h3>Participants</h3>
            <Button size="sm" variant="secondary" onClick={() => { setShowPeople(false); setPeopleClosed(true) }}>Close participants</Button>
          </header>
          <ul>
            {participants.map((person) => {
              const named = labels.find((item) => item.user_id === person.user_id)
              const media = mediaPeople.find((item) => item.identity === named?.livekit_identity)
              return (
                <li key={person.user_id}>
                  <span className="meeting-person">
                    <span className="avatar" aria-hidden="true">{initials(named?.full_name || "Participant")}</span>
                    <span>
                      <strong>{named?.full_name || (person.admission_state === "waiting" ? "Waiting participant" : "Participant")}</strong>
                      <small>
                        {[
                          person.participant_role !== "participant" ? person.participant_role : null,
                          person.admission_state,
                          person.hand_raised ? "hand raised" : null,
                          media ? (media.micOn ? "mic on" : "mic off") : null,
                          media ? (media.cameraOn ? "camera on" : "camera off") : null,
                        ].filter(Boolean).join(" · ")}
                      </small>
                    </span>
                  </span>
                  {canModerate && person.admission_state === "waiting" ? (
                    <span className="meeting-side-actions">
                      <Button size="sm" onClick={() => admitMeetingParticipant(meetingId, person.user_id).then(() => loadPeopleRef.current())}>Admit</Button>
                      <Button size="sm" variant="secondary" onClick={() => rejectMeetingParticipant(meetingId, person.user_id).then(() => loadPeopleRef.current())}>Reject</Button>
                    </span>
                  ) : null}
                  {canModerate && person.user_id !== meeting?.host_user_id && person.admission_state !== "waiting" ? (
                    <details className="meeting-moderation">
                      <summary>Moderation</summary>
                      <span className="meeting-side-actions">
                        {isHost ? (
                          <>
                            <Button size="sm" variant="secondary" onClick={() => transferMeetingHost(meetingId, person.user_id)}>Make host</Button>
                            <Button size="sm" variant="secondary" onClick={() => setMeetingCohost(meetingId, person.user_id, person.participant_role !== "cohost")}>
                              {person.participant_role === "cohost" ? "Remove co-host" : "Make co-host"}
                            </Button>
                          </>
                        ) : null}
                        <Button size="sm" variant="danger" onClick={() => removeMeetingParticipant(meetingId, person.user_id).then(() => loadPeopleRef.current())}>Remove</Button>
                      </span>
                    </details>
                  ) : null}
                </li>
              )
            })}
          </ul>
        </section>
      ) : null}
      {conversationId ? (
        <div hidden={!showChat} className={showChat ? "meeting-chat-slot" : "meeting-chat-slot is-closed"}>
          <MeetingChat
            conversationId={conversationId}
            userId={userId}
            onCount={(count) => {
              setChatCount(count)
              if (showChat) setSeenChatCount(count)
            }}
          />
        </div>
      ) : null}
      <div className="meeting-controls" role="toolbar" aria-label="Meeting controls">
        <button type="button" className={muted ? "meeting-control is-off" : "meeting-control"} onClick={toggleMute} aria-pressed={muted} aria-label={muted ? "Unmute microphone" : "Mute microphone"}>
          {muted ? <IconMicOff /> : <IconMic />}
          <span>{muted ? "Unmute microphone" : "Mute microphone"}</span>
        </button>
        {mediaMode !== "audio" ? (
          <button type="button" className={cameraOff ? "meeting-control is-off" : "meeting-control"} onClick={toggleCamera} aria-pressed={!cameraOff} aria-label={cameraOff ? "Turn camera on" : "Turn camera off"}>
            {cameraOff ? <IconCameraOff /> : <IconCamera />}
            <span>{cameraOff ? "Turn camera on" : "Turn camera off"}</span>
          </button>
        ) : null}
        {mediaMode === "audio" ? null : canShare ? (
          <button type="button" className={sharing ? "meeting-control is-active" : "meeting-control"} onClick={toggleShare} aria-label={sharing ? "Stop sharing" : "Share screen"}>
            <IconScreenShare />
            <span>{sharing ? "Stop sharing" : "Share screen"}</span>
          </button>
        ) : (
          <p className="meeting-quality">Screen sharing is limited to the host.</p>
        )}
        <button
          type="button"
          className={handRaised ? "meeting-control is-active" : "meeting-control"}
          aria-label={handRaised ? "Lower hand" : "Raise hand"}
          onClick={async () => {
            const next = !handRaised
            const result = await setRaiseHand(meetingId, next)
            if (result.ok) setHandRaised(next)
          }}
        >
          <IconHand />
          <span>{handRaised ? "Lower hand" : "Raise hand"}</span>
        </button>
        <button
          type="button"
          className={showChat ? "meeting-control is-active" : "meeting-control"}
          aria-label={showChat ? "Hide chat" : "Show chat"}
          onClick={() => {
            setShowChat((value) => {
              const next = !value
              if (next && window.matchMedia("(max-width: 767px)").matches) {
                setShowPeople(false)
                setPeopleClosed(true)
              }
              return next
            })
            setSeenChatCount(chatCount)
          }}
        >
          <IconMessages />
          <span>{showChat ? "Hide chat" : "Show chat"}</span>
          {unreadChat ? <span className="nav-count">New</span> : null}
        </button>
        <button
          type="button"
          className={peopleOpen ? "meeting-control is-active" : "meeting-control"}
          aria-label={peopleOpen ? "Hide participants" : "Participants"}
          onClick={() => {
            const next = !peopleOpen
            setShowPeople(next)
            setPeopleClosed(!next)
            if (next && window.matchMedia("(max-width: 767px)").matches) setShowChat(false)
          }}
        >
          <IconUsers />
          <span>Participants</span>
        </button>
        <button type="button" className="meeting-control meeting-control-secondary" aria-label="Device settings" onClick={() => setShowSettings(true)}>
          <IconSettings />
          <span>Device settings</span>
        </button>
        <button type="button" className="meeting-control meeting-more" aria-label="More actions" aria-expanded={showMore} onClick={() => setShowMore((value) => !value)}>
          <IconMore />
          <span>More actions</span>
        </button>
        {showMore ? (
          <div className="meeting-more-menu">
            <Button variant="secondary" onClick={() => setShowSettings(true)}>Device settings</Button>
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
          </div>
        ) : null}
        {isHost ? (
          <span className="meeting-host-actions">
            <Button variant="secondary" onClick={() => setMeetingLock(meetingId, !meeting?.locked)}>
              {meeting?.locked ? "Unlock meeting" : "Lock meeting"}
            </Button>
            <Button
              variant="secondary"
              onClick={() => setMeetingScreenSharePolicy(meetingId, meeting?.screen_share_policy === "everyone" ? "host_only" : "everyone")}
            >
              {meeting?.screen_share_policy === "everyone" ? "Restrict screen sharing" : "Allow screen sharing"}
            </Button>
          </span>
        ) : null}
        <button type="button" className="meeting-control is-leave" onClick={onLeave} aria-label="Leave">
          <IconPhoneOff />
          <span>Leave</span>
        </button>
        {canEnd || canModerate ? (
          <Button variant="danger" onClick={() => setConfirmEnd(true)}>End meeting</Button>
        ) : null}
      </div>
      {showSettings ? (
        <Modal title="Device settings" onClose={() => setShowSettings(false)}>
          <div className="meeting-settings">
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
            ) : <p>No microphone is available.</p>}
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
              <p>Speaker selection is unavailable in this browser.</p>
            )}
          </div>
        </Modal>
      ) : null}
      {confirmEnd ? (
        <Modal title="End meeting for everyone" subtitle="This ends the meeting for every participant." onClose={() => setConfirmEnd(false)}>
          <div className="meeting-prejoin-actions">
            <Button variant="danger" onClick={() => { setConfirmEnd(false); onEnd() }}>End meeting for everyone</Button>
            <Button variant="secondary" onClick={() => setConfirmEnd(false)}>Keep meeting open</Button>
          </div>
        </Modal>
      ) : null}
    </section>
  )
}
