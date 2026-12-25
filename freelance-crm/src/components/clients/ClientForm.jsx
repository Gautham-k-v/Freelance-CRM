import { accountStatusLabel } from "../../lib/accountStatus.js"
import PrimaryButton from "../PrimaryButton.jsx"

export default function ClientForm({ form, errors, saving, includeStatus, submitLabel, onChange, onSubmit, onCancel }) {
  return (
    <form className="stack" onSubmit={onSubmit} noValidate>
      <div className="form-grid">
        <Field id="client-name" label="Full name" required error={errors.fullName}>
          <input id="client-name" value={form.fullName} autoComplete="name" onChange={(event) => onChange("fullName", event.target.value)} />
        </Field>
        <Field id="client-email" label="Email" required error={errors.email}>
          <input id="client-email" type="email" value={form.email} autoComplete="email" onChange={(event) => onChange("email", event.target.value)} />
        </Field>
        <Field id="client-phone" label="Phone" error={errors.phone}>
          <input id="client-phone" value={form.phone} autoComplete="tel" onChange={(event) => onChange("phone", event.target.value)} />
        </Field>
        <Field id="client-company" label="Company name" error={errors.companyName}>
          <input id="client-company" value={form.companyName} onChange={(event) => onChange("companyName", event.target.value)} />
        </Field>
        <Field id="client-website" label="Website" error={errors.website} className="span-2">
          <input id="client-website" value={form.website} placeholder="https://" onChange={(event) => onChange("website", event.target.value)} />
        </Field>
        <Field id="client-address" label="Address" error={errors.address} className="span-2">
          <input id="client-address" value={form.address} onChange={(event) => onChange("address", event.target.value)} />
        </Field>
        <Field id="client-notes" label="Notes" error={errors.notes} className="span-2">
          <textarea id="client-notes" value={form.notes} onChange={(event) => onChange("notes", event.target.value)} />
        </Field>
        {includeStatus ? (
          <Field id="client-status" label="Status">
            {form.status === "active" || form.status === "inactive" ? (
              <select id="client-status" value={form.status} onChange={(event) => onChange("status", event.target.value)}>
                <option value="active">Active</option>
                <option value="inactive">Inactive</option>
              </select>
            ) : (
              <input id="client-status" value={accountStatusLabel(form.status)} readOnly />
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
