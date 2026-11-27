import { cloneElement, useState } from "react"
import { LEAD_SOURCES, LEAD_STATUSES } from "../data/mockData.js"
import { useCrm } from "../context/CrmContext.jsx"
import PrimaryButton from "./PrimaryButton.jsx"

const EMPTY = {
  name: "",
  company: "",
  email: "",
  phone: "",
  source: "",
  status: "New",
  notes: "",
}

function validate(values) {
  const errors = {}
  if (!values.name.trim()) errors.name = "Name is required."
  if (!values.email.trim()) errors.email = "Email is required."
  else if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(values.email.trim())) errors.email = "Enter a valid email address."
  if (values.phone.trim() && !/^[0-9+().\-\s]{7,20}$/.test(values.phone.trim())) {
    errors.phone = "Enter a valid phone number."
  }
  if (!values.source) errors.source = "Select a lead source."
  if (!values.status) errors.status = "Select a status."
  return errors
}

export default function AddLeadForm({ onDone, onCancel, idPrefix = "lead" }) {
  const { addLead } = useCrm()
  const [values, setValues] = useState(EMPTY)
  const [errors, setErrors] = useState({})

  function update(field, value) {
    setValues((prev) => ({ ...prev, [field]: value }))
    setErrors((prev) => ({ ...prev, [field]: undefined }))
  }

  function onSubmit(event) {
    event.preventDefault()
    const nextErrors = validate(values)
    setErrors(nextErrors)
    const firstInvalid = Object.keys(nextErrors)[0]
    if (firstInvalid) {
      document.getElementById(`${idPrefix}-${firstInvalid}`)?.focus()
      return
    }
    addLead(values)
    onDone()
  }

  return (
    <form className="lead-form" onSubmit={onSubmit} noValidate>
      <div className="form-grid">
        <Field id={`${idPrefix}-name`} label="Name" required error={errors.name}>
          <input
            id={`${idPrefix}-name`}
            name="name"
            value={values.name}
            autoComplete="name"
            placeholder="Jordan Hale"
            aria-invalid={Boolean(errors.name)}
            onChange={(event) => update("name", event.target.value)}
          />
        </Field>
        <Field id={`${idPrefix}-company`} label="Company" error={errors.company}>
          <input
            id={`${idPrefix}-company`}
            name="company"
            value={values.company}
            autoComplete="organization"
            placeholder="Hale & Co"
            onChange={(event) => update("company", event.target.value)}
          />
        </Field>
        <Field id={`${idPrefix}-email`} label="Email" required error={errors.email}>
          <input
            id={`${idPrefix}-email`}
            name="email"
            type="email"
            inputMode="email"
            value={values.email}
            autoComplete="email"
            placeholder="name@company.com"
            aria-invalid={Boolean(errors.email)}
            onChange={(event) => update("email", event.target.value)}
          />
        </Field>
        <Field id={`${idPrefix}-phone`} label="Phone" error={errors.phone}>
          <input
            id={`${idPrefix}-phone`}
            name="phone"
            type="tel"
            inputMode="tel"
            value={values.phone}
            autoComplete="tel"
            placeholder="+1 (555) 000-0000"
            aria-invalid={Boolean(errors.phone)}
            onChange={(event) => update("phone", event.target.value)}
          />
        </Field>
        <Field id={`${idPrefix}-source`} label="Lead source" required error={errors.source}>
          <select
            id={`${idPrefix}-source`}
            name="source"
            value={values.source}
            aria-invalid={Boolean(errors.source)}
            onChange={(event) => update("source", event.target.value)}
          >
            <option value="">Select a source</option>
            {LEAD_SOURCES.map((source) => (
              <option key={source} value={source}>
                {source}
              </option>
            ))}
          </select>
        </Field>
        <Field id={`${idPrefix}-status`} label="Lead status" required error={errors.status}>
          <select
            id={`${idPrefix}-status`}
            name="status"
            value={values.status}
            aria-invalid={Boolean(errors.status)}
            onChange={(event) => update("status", event.target.value)}
          >
            {LEAD_STATUSES.map((status) => (
              <option key={status} value={status}>
                {status}
              </option>
            ))}
          </select>
        </Field>
        <Field id={`${idPrefix}-notes`} label="Notes" className="span-2" error={errors.notes}>
          <textarea
            id={`${idPrefix}-notes`}
            name="notes"
            rows={4}
            value={values.notes}
            placeholder="What do they need, and when should you follow up?"
            onChange={(event) => update("notes", event.target.value)}
          />
        </Field>
      </div>
      <div className="form-actions">
        <button type="button" className="btn btn-secondary" onClick={onCancel}>
          Cancel
        </button>
        <PrimaryButton type="submit">Add lead</PrimaryButton>
      </div>
    </form>
  )
}

function Field({ id, label, required, error, className = "", children }) {
  return (
    <div className={`field ${error ? "has-error" : ""} ${className}`.trim()}>
      <label htmlFor={id}>
        {label}
        {required ? <span className="req"> *</span> : null}
      </label>
      {cloneElement(children, {
        "aria-describedby": error ? `${id}-error` : undefined,
      })}
      {error ? (
        <p className="field-error" id={`${id}-error`}>
          {error}
        </p>
      ) : null}
    </div>
  )
}
