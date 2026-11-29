import PrimaryButton from "../PrimaryButton.jsx"
import { EXPENSE_CATEGORIES, EXPENSE_PAYMENT_METHODS } from "../../lib/expenseValidation.js"

export default function ExpenseForm({ form, errors, saving, submitLabel, onChange, onSubmit, onCancel }) {
  return (
    <form className="stack" onSubmit={onSubmit} noValidate>
      <div className="form-grid">
        <Field id="expense-title" label="Title" required error={errors.title} className="span-2">
          <input id="expense-title" maxLength={160} value={form.title} onChange={(event) => onChange("title", event.target.value)} />
        </Field>
        <Field id="expense-amount" label="Amount" required error={errors.amount}>
          <input id="expense-amount" inputMode="decimal" value={form.amount} onChange={(event) => onChange("amount", event.target.value)} />
        </Field>
        <Field id="expense-category" label="Category" required error={errors.category}>
          <select id="expense-category" value={form.category} onChange={(event) => onChange("category", event.target.value)}>
            <option value="">Choose a category</option>
            {EXPENSE_CATEGORIES.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </Field>
        <Field id="expense-date" label="Expense date" required error={errors.expenseDate}>
          <input id="expense-date" type="date" value={form.expenseDate} onChange={(event) => onChange("expenseDate", event.target.value)} />
        </Field>
        <Field id="expense-method" label="Payment method" error={errors.paymentMethod}>
          <select id="expense-method" value={form.paymentMethod} onChange={(event) => onChange("paymentMethod", event.target.value)}>
            <option value="">No method</option>
            {EXPENSE_PAYMENT_METHODS.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </Field>
        <Field id="expense-description" label="Description" error={errors.description} className="span-2">
          <textarea id="expense-description" maxLength={1000} value={form.description} onChange={(event) => onChange("description", event.target.value)} />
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
