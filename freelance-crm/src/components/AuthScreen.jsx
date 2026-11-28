export default function AuthScreen({ title, subtitle, children, footer }) {
  return (
    <main className="auth-screen">
      <section className="auth-card">
        <div className="brand">
          <span className="brand-mark">F</span>
          <span className="brand-text">
            <strong>Freelance CRM</strong>
            <small>Secure workspace</small>
          </span>
        </div>
        {title ? <h1>{title}</h1> : null}
        {subtitle ? <p className="auth-lead">{subtitle}</p> : null}
        {children}
        {footer ? <div className="auth-footer">{footer}</div> : null}
      </section>
    </main>
  )
}
