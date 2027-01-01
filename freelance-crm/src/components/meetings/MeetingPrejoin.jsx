import { useEffect, useRef, useState } from "react"
import Button from "../Button.jsx"
import { initials } from "../../utils/format.js"

export default function MeetingPrejoin({
  title,
  mediaMode,
  audioOnly,
  displayName,
  onJoin,
  onCancel,
}) {
  const videoRef = useRef(null)
  const streamRef = useRef(null)
  const [cameraOff, setCameraOff] = useState(audioOnly || mediaMode === "audio")
  const [muted, setMuted] = useState(false)
  const [previewEnabled, setPreviewEnabled] = useState(false)
  const [devices, setDevices] = useState({ audioinput: [], videoinput: [] })
  const [selected, setSelected] = useState({ audioinput: "", videoinput: "" })
  const [error, setError] = useState("")
  const wantsVideo = !(audioOnly || mediaMode === "audio")

  useEffect(() => {
    let cancelled = false

    async function startPreview() {
      if (!previewEnabled) return
      try {
        const stream = await navigator.mediaDevices.getUserMedia({
          audio: selected.audioinput ? { deviceId: { exact: selected.audioinput } } : true,
          video: wantsVideo && !cameraOff
            ? (selected.videoinput ? { deviceId: { exact: selected.videoinput } } : true)
            : false,
        })
        if (cancelled) {
          stream.getTracks().forEach((track) => track.stop())
          return
        }
        streamRef.current?.getTracks().forEach((track) => track.stop())
        streamRef.current = stream
        if (videoRef.current) {
          videoRef.current.srcObject = stream
        }
        const listed = await navigator.mediaDevices.enumerateDevices()
        if (!cancelled) {
          setDevices({
            audioinput: listed.filter((device) => device.kind === "audioinput"),
            videoinput: listed.filter((device) => device.kind === "videoinput"),
          })
        }
        setError("")
      } catch (previewError) {
        const message = String(previewError?.message || "")
        if (/permission|notallowed/i.test(message)) {
          setError("Camera or microphone permission was denied.")
        } else {
          setError("A camera or microphone preview is not available.")
        }
      }
    }

    startPreview()
    return () => {
      cancelled = true
      streamRef.current?.getTracks().forEach((track) => track.stop())
      streamRef.current = null
    }
  }, [cameraOff, previewEnabled, selected.audioinput, selected.videoinput, wantsVideo])

  useEffect(() => {
    streamRef.current?.getAudioTracks().forEach((track) => {
      track.enabled = !muted
    })
  }, [muted])

  function stopPreview() {
    streamRef.current?.getTracks().forEach((track) => track.stop())
    streamRef.current = null
    if (videoRef.current) videoRef.current.srcObject = null
  }

  return (
    <section className="meeting-prejoin" aria-labelledby="meeting-prejoin-title">
      <header>
        <h2 id="meeting-prejoin-title">{title || "Join meeting"}</h2>
        <p>Camera and microphone stay off until you start a preview. Media is not published until you join.</p>
      </header>
      <div className="meeting-prejoin-preview">
        {previewEnabled && wantsVideo && !cameraOff ? (
          <video ref={videoRef} muted playsInline autoPlay aria-label="Camera preview" />
        ) : (
          <div className="meeting-avatar-fallback" aria-hidden="true">{initials(displayName)}</div>
        )}
      </div>
      {!previewEnabled ? (
        <Button variant="secondary" onClick={() => setPreviewEnabled(true)}>Start preview</Button>
      ) : null}
      {error ? <p className="meeting-error" role="alert">{error}</p> : null}
      <div className="meeting-prejoin-controls">
        <Button variant="secondary" aria-pressed={muted} onClick={() => setMuted((value) => !value)}>
          {muted ? "Unmute microphone" : "Mute microphone"}
        </Button>
        {wantsVideo ? (
          <Button variant="secondary" aria-pressed={!cameraOff} onClick={() => setCameraOff((value) => !value)}>
            {cameraOff ? "Turn camera on" : "Turn camera off"}
          </Button>
        ) : null}
      </div>
      <div className="meeting-prejoin-devices">
        <label>
          Microphone
          <select
            value={selected.audioinput}
            onChange={(event) => setSelected((current) => ({ ...current, audioinput: event.target.value }))}
          >
            <option value="">Default microphone</option>
            {devices.audioinput.map((device) => (
              <option key={device.deviceId} value={device.deviceId}>{device.label || "Microphone"}</option>
            ))}
          </select>
        </label>
        {wantsVideo ? (
          <label>
            Camera
            <select
              value={selected.videoinput}
              onChange={(event) => setSelected((current) => ({ ...current, videoinput: event.target.value }))}
            >
              <option value="">Default camera</option>
              {devices.videoinput.map((device) => (
                <option key={device.deviceId} value={device.deviceId}>{device.label || "Camera"}</option>
              ))}
            </select>
          </label>
        ) : null}
      </div>
      <div className="meeting-prejoin-actions">
        <Button
          onClick={() => {
            stopPreview()
            onJoin({
              audioOnly: audioOnly || mediaMode === "audio",
              startMuted: muted,
              startCameraOff: cameraOff,
              audioInputId: selected.audioinput,
              videoInputId: selected.videoinput,
            })
          }}
        >
          Join meeting
        </Button>
        <Button
          variant="secondary"
          onClick={() => {
            stopPreview()
            onCancel()
          }}
        >
          Cancel
        </Button>
      </div>
    </section>
  )
}
