import { useEffect, useRef, useState } from "react"
import Button from "../Button.jsx"
import { issueMeetingToken } from "../../lib/meetingApi.js"

export default function MeetingStage({
  meetingId,
  mediaMode,
  audioOnly,
  title,
  onLeave,
  onEnd,
  canEnd,
}) {
  const localVideoRef = useRef(null)
  const remoteRef = useRef(null)
  const roomRef = useRef(null)
  const [status, setStatus] = useState("Connecting")
  const [muted, setMuted] = useState(false)
  const [cameraOff, setCameraOff] = useState(audioOnly || mediaMode === "audio")
  const [error, setError] = useState("")
  const [sharing, setSharing] = useState(false)

  useEffect(() => {
    let cancelled = false
    let room

    async function connect() {
      const issued = await issueMeetingToken(meetingId)
      if (!issued.ok) {
        setError(issued.error)
        setStatus("Failed connection")
        return
      }
      const livekit = await import("livekit-client")
      if (cancelled) return
      room = new livekit.Room({ adaptiveStream: true, dynacast: true })
      roomRef.current = room

      room.on(livekit.RoomEvent.ConnectionStateChanged, (state) => {
        setStatus(String(state))
      })
      room.on(livekit.RoomEvent.ConnectionQualityChanged, (quality) => {
        setStatus(`Connected · ${quality}`)
      })
      room.on(livekit.RoomEvent.Reconnecting, () => setStatus("Reconnecting"))
      room.on(livekit.RoomEvent.Reconnected, () => setStatus("Connected"))
      room.on(livekit.RoomEvent.TrackSubscribed, (track) => {
        const node = track.attach()
        node.autoplay = true
        if (track.kind === "video") node.className = "meeting-remote-video"
        remoteRef.current?.appendChild(node)
      })
      room.on(livekit.RoomEvent.TrackUnsubscribed, (track) => {
        track.detach().forEach((node) => node.remove())
      })
      room.on(livekit.RoomEvent.Disconnected, () => {
        setStatus("Disconnected")
      })

      try {
        await room.connect(issued.url, issued.token)
        await room.localParticipant.setMicrophoneEnabled(true)
        if (!audioOnly && mediaMode !== "audio") {
          await room.localParticipant.setCameraEnabled(true)
          const publication = room.localParticipant.getTrackPublication(livekit.Track.Source.Camera)
          if (publication?.track && localVideoRef.current) {
            publication.track.attach(localVideoRef.current)
          }
        }
        setStatus("Connected")
      } catch (connectError) {
        const message = String(connectError?.message || "")
        if (/permission|notallowed/i.test(message)) {
          setError("Camera or microphone permission was denied.")
        } else if (/notfound|device/i.test(message)) {
          setError("No camera or microphone is available.")
        } else {
          setError("The meeting could not connect.")
        }
        setStatus("Failed connection")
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

  return (
    <section className="meeting-stage" aria-label={title || "Meeting"}>
      <header className="meeting-stage-head">
        <div>
          <h2>{title || "Meeting"}</h2>
          <p role="status">{status}</p>
        </div>
        <p className="meeting-quality">{status}</p>
      </header>
      {error ? <p className="meeting-error" role="alert">{error}</p> : null}
      <div className="meeting-canvas">
        <video ref={localVideoRef} className="meeting-local-video" muted playsInline autoPlay />
        <div ref={remoteRef} className="meeting-remote-grid" />
      </div>
      <div className="meeting-controls">
        <Button variant="secondary" onClick={toggleMute}>{muted ? "Unmute microphone" : "Mute microphone"}</Button>
        {mediaMode !== "audio" ? (
          <Button variant="secondary" onClick={toggleCamera}>{cameraOff ? "Turn camera on" : "Turn camera off"}</Button>
        ) : null}
        <Button variant="secondary" onClick={toggleShare}>{sharing ? "Stop sharing" : "Share screen"}</Button>
        <Button variant="secondary" onClick={onLeave}>Leave</Button>
        {canEnd ? <Button variant="danger" onClick={onEnd}>End meeting</Button> : null}
      </div>
    </section>
  )
}
