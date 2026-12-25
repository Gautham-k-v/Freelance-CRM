import { accountStatusLabel } from "../../lib/accountStatus.js"
import PrimaryButton from "../PrimaryButton.jsx"
import { EMPLOYMENT_TYPES, PAY_TYPES } from "../../lib/developerValidation.js"

export default function DeveloperForm({ form, errors, saving, includeStatus, submitLabel, onChange, onSubmit, onCancel }) {
  return (
    <form className="stack" onSubmit={onSubmit} noValidate>
      <div className="form-grid">
        <Field id="developer-name" label="Full name" required error={errors.fullName}>
          <input id="developer-name" value={form.fullName} autoComplete="off" onChange={(event) => onChange("fullName", event.target.value)} />
        </Field>
        <Field id="developer-email" label="Email" required error={errors.email}>
          <input id="developer-email" type="email" value={form.email} autoComplete="off" onChange={(event) => onChange("email", event.target.value)} />
        </Field>
        <Field id="developer-phone" label="Phone" error={errors.phone}>
          <input id="developer-phone" value={form.phone} autoComplete="off" onChange={(event) => onChange("phone", event.target.value)} />
        </Field>
        <Field id="developer-avatar" label="Profile image address" error={errors.avatarUrl}>
          <input id="developer-avatar" value={form.avatarUrl} placeholder="https://" onChange={(event) => onChange("avatarUrl", event.target.value)} />
        </Field>
        <Field id="developer-designation" label="Designation" error={errors.designation}>
          <input id="developer-designation" value={form.designation} onChange={(event) => onChange("designation", event.target.value)} />
        </Field>
        <Field id="developer-department" label="Department" error={errors.department}>
          <input id="developer-department" value={form.department} onChange={(event) => onChange("department", event.target.value)} />
        </Field>
        <Field id="developer-employment" label="Employment type">
          <select id="developer-employment" value={form.employmentType} onChange={(event) => onChange("employmentType", event.target.value)}>
            <option value="">Not set</option>
            {EMPLOYMENT_TYPES.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </Field>
        <Field id="developer-joined" label="Date joined" error={errors.dateJoined}>
          <input id="developer-joined" type="date" value={form.dateJoined} onChange={(event) => onChange("dateJoined", event.target.value)} />
        </Field>
        <Field id="developer-skills" label="Skills" className="span-2">
          <textarea id="developer-skills" value={form.skills} onChange={(event) => onChange("skills", event.target.value)} />
        </Field>
        <Field id="developer-experience" label="Experience" className="span-2">
          <textarea id="developer-experience" value={form.experience} onChange={(event) => onChange("experience", event.target.value)} />
        </Field>
        <Field id="developer-pay" label="Salary / pay rate" error={errors.payRate}>
          <input id="developer-pay" inputMode="decimal" value={form.payRate} onChange={(event) => onChange("payRate", event.target.value)} />
        </Field>
        <Field id="developer-pay-type" label="Payment type">
          <select id="developer-pay-type" value={form.payType} onChange={(event) => onChange("payType", event.target.value)}>
            <option value="">Not set</option>
            {PAY_TYPES.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </Field>
        <Field id="developer-notes" label="Notes" className="span-2">
          <textarea id="developer-notes" value={form.notes} onChange={(event) => onChange("notes", event.target.value)} />
        </Field>
        {includeStatus ? (
          <Field id="developer-status" label="Status">
            {form.status === "active" || form.status === "inactive" ? (
              <select id="developer-status" value={form.status} onChange={(event) => onChange("status", event.target.value)}>
                <option value="active">Active</option>
                <option value="inactive">Inactive</option>
              </select>
            ) : (
              <input id="developer-status" value={accountStatusLabel(form.status)} readOnly />
            )}
          </Field>
        ) : null}
      </div>
      {errors.form ? <p className="form-banner">{errors.form}</p> : null}
      <div className="form-actions">
        <PrimaryButton type="submit" disabled={saving}>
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
