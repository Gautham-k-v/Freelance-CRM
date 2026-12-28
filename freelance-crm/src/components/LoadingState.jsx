import Skeleton from "./Skeleton.jsx"

export default function LoadingState({ label = "Loading", lines = 3 }) {
  return (
    <div className="loading-state" role="status" aria-live="polite">
      <Skeleton lines={lines} label={label} />
      <p>{label}…</p>
    </div>
  )
}
