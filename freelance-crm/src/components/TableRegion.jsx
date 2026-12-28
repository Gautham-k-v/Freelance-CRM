export default function TableRegion({ label, children }) {
  return (
    <div className="only-table card" tabIndex={0} role="region" aria-label={label}>
      {children}
    </div>
  )
}
