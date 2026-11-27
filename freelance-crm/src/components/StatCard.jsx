export default function StatCard({ icon, label, value, hint }) {
  return (
    <article className="stat-card">
      <div className="stat-top">
        <p className="stat-label">{label}</p>
        <span className="stat-icon">{icon}</span>
      </div>
      <p className="stat-value">{value}</p>
      {hint ? <p className="stat-hint">{hint}</p> : null}
    </article>
  )
}
