import { humanStatus } from "../../lib/projectFields.js"
import { PROJECT_STATUSES, accountLabel, leadLabel } from "../../lib/projectValidation.js"
import PrimaryButton from "../PrimaryButton.jsx"

export default function ProjectForm({ form, errors, saving, choices, submitLabel, onChange, onSubmit, onCancel }) {
  const statuses = PROJECT_STATUSES.some((item) => item[0] === form.status)
    ? PROJECT_STATUSES
    : [[form.status, humanStatus(form.status) || form.status], ...PROJECT_STATUSES]
  const selectedLead = choices.leads.find((lead) => String(lead.id) === String(form.leadId))
  const linkedClientId = selectedLead?.client_user_id || ""
  const clientDiffers = Boolean(linkedClientId) && form.clientUserId !== linkedClientId

  return (
    <form className="stack" onSubmit={onSubmit} noValidate>
      <div className="form-grid">
        <Field id="project-name" label="Project name" required error={errors.name} className="span-2">
          <input id="project-name" value={form.name} onChange={(event) => onChange("name", event.target.value)} />
        </Field>
        <Field id="project-lead" label="Project lead" required error={errors.leadId}>
          <select id="project-lead" value={form.leadId} onChange={(event) => onChange("leadId", event.target.value)}>
            <option value="">Choose a lead</option>
            {choices.leads.map((lead) => (
              <option key={lead.id} value={lead.id}>
                {leadLabel(lead)}
              </option>
            ))}
          </select>
        </Field>
        <Field id="project-budget" label="Budget" required error={errors.budget}>
          <input id="project-budget" inputMode="decimal" value={form.budget} onChange={(event) => onChange("budget", event.target.value)} />
        </Field>
        <Field id="project-description" label="Description" error={errors.description} className="span-2">
          <textarea id="project-description" value={form.description} onChange={(event) => onChange("description", event.target.value)} />
        </Field>
        <Field id="project-status" label="Status" error={errors.status}>
          <select id="project-status" value={form.status} onChange={(event) => onChange("status", event.target.value)}>
            {statuses.map((item) => (
              <option key={item[0]} value={item[0]}>
                {item[1]}
              </option>
            ))}
          </select>
        </Field>
        <Field id="project-start" label="Start date" error={errors.startDate}>
          <input id="project-start" type="date" value={form.startDate} onChange={(event) => onChange("startDate", event.target.value)} />
        </Field>
        <Field id="project-deadline" label="Deadline" error={errors.deadline}>
          <input id="project-deadline" type="date" value={form.deadline} onChange={(event) => onChange("deadline", event.target.value)} />
        </Field>
        <Field id="project-client" label="Client" error={errors.clientUserId}>
          <select id="project-client" value={form.clientUserId} onChange={(event) => onChange("clientUserId", event.target.value)}>
            <option value="">Not linked</option>
            {choices.clients.map((client) => (
              <option key={client.user_id} value={client.user_id}>
                {accountLabel(client)}
              </option>
            ))}
          </select>
        </Field>
        {clientDiffers ? (
          <p className="form-banner span-2">
            The selected client differs from the client linked to this lead. The project will be associated with the manually selected client.
          </p>
        ) : null}
        <Field id="project-employer" label="Employer" error={errors.employerUserId}>
          <select id="project-employer" value={form.employerUserId} onChange={(event) => onChange("employerUserId", event.target.value)}>
            <option value="">Not linked</option>
            {choices.employers.map((employer) => (
              <option key={employer.user_id} value={employer.user_id}>
                {accountLabel(employer)}
              </option>
            ))}
          </select>
        </Field>
        <Field id="project-scope" label="Scope" error={errors.scope} className="span-2">
          <textarea id="project-scope" value={form.scope} onChange={(event) => onChange("scope", event.target.value)} />
        </Field>
      </div>
      <p className="stat-hint">Progress is calculated from completed tasks. It is not edited on this form.</p>
      {choices.message ? <p className="form-banner">{choices.message}</p> : null}
      {choices.ready && choices.leadListTruncated ? (
        <p className="stat-hint">The lead list shows the first 1000 names. A project whose lead is outside that list still keeps its current lead.</p>
      ) : null}
      {!choices.ready ? <p className="stat-hint">Loading leads, clients, and employers…</p> : null}
      {choices.ready && choices.leads.length === 0 ? <p className="form-banner">No leads are stored yet. A project needs an existing lead.</p> : null}
      {errors.form ? <p className="form-banner">{errors.form}</p> : null}
      <div className="form-actions">
        <PrimaryButton type="submit" disabled={saving || !choices.ready}>
          {saving ? "Saving…" : submitLabel}
        </PrimaryButton>
        <button type="button" className="btn btn-secondary" onClick={onCancel} disabled={saving}>
          Cancel
        </button>
      </div>
    </form>
  )
}

function Field({ id, label, required, error, className = "", children }) {
  return (
    <div className={`field ${className} ${error ? "has-error" : ""}`.trim()}>
      <label htmlFor={id}>
        {label} {required ? <span className="req">*</span> : null}
      </label>
      {children}
      {error ? <p className="field-error">{error}</p> : null}
    </div>
  )
}
