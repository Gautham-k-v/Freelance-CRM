import { accountStatusLabel } from "../../lib/accountStatus.js"
import PrimaryButton from "../PrimaryButton.jsx"

export default function EmployerForm({ form, errors, saving, includeStatus, submitLabel, onChange, onSubmit, onCancel }) {
  return (
    <form className="stack" onSubmit={onSubmit} noValidate>
      <div className="form-grid">
        <Field id="employer-name" label="Full name" required error={errors.fullName}>
          <input id="employer-name" value={form.fullName} autoComplete="name" onChange={(event) => onChange("fullName", event.target.value)} />
        </Field>
        <Field id="employer-email" label="Email" required error={errors.email}>
          <input id="employer-email" type="email" value={form.email} autoComplete="email" onChange={(event) => onChange("email", event.target.value)} />
        </Field>
        <Field id="employer-phone" label="Phone" error={errors.phone}>
          <input id="employer-phone" value={form.phone} autoComplete="tel" onChange={(event) => onChange("phone", event.target.value)} />
        </Field>
        <Field id="employer-company" label="Company name" error={errors.companyName}>
          <input id="employer-company" value={form.companyName} onChange={(event) => onChange("companyName", event.target.value)} />
        </Field>
        <Field id="employer-website" label="Website" error={errors.website} className="span-2">
          <input id="employer-website" value={form.website} placeholder="https://" onChange={(event) => onChange("website", event.target.value)} />
        </Field>
        <Field id="employer-address" label="Address" error={errors.address} className="span-2">
          <input id="employer-address" value={form.address} onChange={(event) => onChange("address", event.target.value)} />
        </Field>
        <Field id="employer-description" label="Company description" error={errors.companyDescription} className="span-2">
          <textarea id="employer-description" value={form.companyDescription} onChange={(event) => onChange("companyDescription", event.target.value)} />
        </Field>
        <Field id="employer-notes" label="Notes" error={errors.notes} className="span-2">
          <textarea id="employer-notes" value={form.notes} onChange={(event) => onChange("notes", event.target.value)} />
        </Field>
        {includeStatus ? (
          <Field id="employer-status" label="Status">
            {form.status === "active" || form.status === "inactive" ? (
              <select id="employer-status" value={form.status} onChange={(event) => onChange("status", event.target.value)}>
                <option value="active">Active</option>
                <option value="inactive">Inactive</option>
              </select>
            ) : (
              <input id="employer-status" value={accountStatusLabel(form.status)} readOnly />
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
