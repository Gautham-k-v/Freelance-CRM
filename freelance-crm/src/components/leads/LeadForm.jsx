import PrimaryButton from "../PrimaryButton.jsx"
import { LEAD_STATUSES } from "../../lib/leadValidation.js"

export default function LeadForm({ form, errors, saving, submitLabel, onChange, onSubmit, onCancel }) {
  const statuses = LEAD_STATUSES.some(([value]) => value === form.status)
    ? LEAD_STATUSES
    : [[form.status, form.status || "Stored status"], ...LEAD_STATUSES]

  return (
    <form className="stack" onSubmit={onSubmit} noValidate>
      <div className="form-grid">
        <Field id="lead-name" label="Name" required error={errors.name}>
          <input id="lead-name" maxLength={200} value={form.name} onChange={(event) => onChange("name", event.target.value)} />
        </Field>
        <Field id="lead-company" label="Company" error={errors.companyName}>
          <input id="lead-company" maxLength={200} value={form.companyName} onChange={(event) => onChange("companyName", event.target.value)} />
        </Field>
        <Field id="lead-email" label="Email" error={errors.email}>
          <input id="lead-email" type="email" maxLength={254} value={form.email} onChange={(event) => onChange("email", event.target.value)} />
        </Field>
        <Field id="lead-phone" label="Phone" error={errors.phone}>
          <input id="lead-phone" maxLength={20} value={form.phone} onChange={(event) => onChange("phone", event.target.value)} />
        </Field>
        <Field id="lead-source" label="Source" error={errors.source}>
          <input id="lead-source" maxLength={200} value={form.source} onChange={(event) => onChange("source", event.target.value)} />
        </Field>
        <Field id="lead-service" label="Service required" error={errors.serviceRequired}>
          <input id="lead-service" maxLength={200} value={form.serviceRequired} onChange={(event) => onChange("serviceRequired", event.target.value)} />
        </Field>
        <Field id="lead-budget" label="Budget" error={errors.budget}>
          <input id="lead-budget" inputMode="decimal" value={form.budget} onChange={(event) => onChange("budget", event.target.value)} />
        </Field>
        <Field id="lead-status" label="Status" required error={errors.status}>
          <select id="lead-status" value={form.status} onChange={(event) => onChange("status", event.target.value)}>
            {statuses.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </Field>
      </div>
      {errors.form ? <p className="form-banner">{errors.form}</p> : null}
      <div className="form-actions">
        <PrimaryButton type="submit" disabled={saving}>{saving ? "Saving…" : submitLabel}</PrimaryButton>
        <button type="button" className="btn btn-secondary" onClick={onCancel} disabled={saving}>Cancel</button>
      </div>
    </form>
  )
}

function Field({ id, label, required, error, children }) {
  return (
    <div className={`field ${error ? "has-error" : ""}`.trim()}>
      <label htmlFor={id}>
        {label} {required ? <span className="req">*</span> : null}
      </label>
      {children}
      {error ? <p className="field-error">{error}</p> : null}
    </div>
  )
}
