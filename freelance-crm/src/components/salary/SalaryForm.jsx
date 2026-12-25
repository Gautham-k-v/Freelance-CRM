import PrimaryButton from "../PrimaryButton.jsx"
import {
  SALARY_PAYMENT_METHODS,
  SALARY_PAY_TYPES,
  SALARY_STATUSES,
  previewSalaryNet,
} from "../../lib/salaryValidation.js"
import { formatInr } from "../../utils/format.js"

export default function SalaryForm({ form, errors, employees, saving, mode, submitLabel, onChange, onSubmit, onCancel }) {
  const notesOnly = mode === "notes"
  const net = previewSalaryNet(form)
  const employeeOptions = [...employees].sort((a, b) => employeeChoice(a).localeCompare(employeeChoice(b)))

  function change(key, value) {
    if (key === "employeeUserId") {
      const employee = employees.find((item) => item.user_id === value)
      onChange({
        employeeUserId: value,
        payType: employee?.pay_type || "",
        month: "",
        periodStart: "",
        periodEnd: "",
      })
      return
    }
    if (key === "payType") {
      onChange({
        payType: value,
        month: value === "monthly" ? form.month : "",
        periodStart: value === "monthly" ? "" : form.periodStart,
        periodEnd: value === "monthly" ? "" : form.periodEnd,
      })
      return
    }
    if (key === "month") {
      onChange({ month: value, periodStart: "", periodEnd: "" })
      return
    }
    if (key === "status" && value !== "paid") {
      onChange({ status: value, paidOn: "", paymentMethod: "" })
      return
    }
    onChange({ [key]: value })
  }

  if (notesOnly) {
    return (
      <form className="stack" onSubmit={onSubmit} noValidate>
        <p className="stat-hint">A paid salary record can only be changed in its notes.</p>
        <Field id="salary-notes" label="Notes" error={errors.notes}>
          <textarea id="salary-notes" maxLength={1000} value={form.notes} disabled={saving} onChange={(event) => change("notes", event.target.value)} />
        </Field>
        {errors.form ? <p className="form-banner">{errors.form}</p> : null}
        <div className="form-actions">
          <PrimaryButton type="submit" disabled={saving}>{saving ? "Saving…" : submitLabel}</PrimaryButton>
          <button type="button" className="btn btn-secondary" onClick={onCancel} disabled={saving}>Cancel</button>
        </div>
      </form>
    )
  }

  return (
    <form className="stack" onSubmit={onSubmit} noValidate>
      <div className="form-grid">
        <Field id="salary-employee" label="Employee" required error={errors.employeeUserId} className="span-2">
          <select id="salary-employee" value={form.employeeUserId} disabled={saving} onChange={(event) => change("employeeUserId", event.target.value)}>
            <option value="">Choose an employee</option>
            {employeeOptions.map((employee) => (
              <option key={employee.user_id} value={employee.user_id}>{employeeChoice(employee)}</option>
            ))}
          </select>
        </Field>
        <Field id="salary-pay-type" label="Compensation type" required error={errors.payType}>
          <select id="salary-pay-type" value={form.payType} disabled={saving} onChange={(event) => change("payType", event.target.value)}>
            <option value="">Choose a type</option>
            {SALARY_PAY_TYPES.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </Field>
        <Field id="salary-status" label="Status" required error={errors.status}>
          <select id="salary-status" value={form.status} disabled={saving} onChange={(event) => change("status", event.target.value)}>
            {SALARY_STATUSES.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </Field>
        {form.payType === "monthly" ? (
          <Field id="salary-month" label="Salary month" required error={errors.period} className="span-2">
            <input id="salary-month" type="month" value={form.month} disabled={saving} onChange={(event) => change("month", event.target.value)} />
          </Field>
        ) : null}
        {form.payType === "hourly" || form.payType === "per_project" ? (
          <>
            <Field id="salary-start" label="Period start" required error={errors.period}>
              <input id="salary-start" type="date" value={form.periodStart} disabled={saving} onChange={(event) => change("periodStart", event.target.value)} />
            </Field>
            <Field id="salary-end" label="Period end" required>
              <input id="salary-end" type="date" value={form.periodEnd} disabled={saving} onChange={(event) => change("periodEnd", event.target.value)} />
            </Field>
          </>
        ) : null}
        <Field id="salary-gross" label="Gross amount" required error={errors.grossAmount}>
          <input id="salary-gross" inputMode="decimal" value={form.grossAmount} disabled={saving} onChange={(event) => change("grossAmount", event.target.value)} />
        </Field>
        <Field id="salary-bonus" label="Bonus" error={errors.bonus}>
          <input id="salary-bonus" inputMode="decimal" value={form.bonus} placeholder="0" disabled={saving} onChange={(event) => change("bonus", event.target.value)} />
        </Field>
        <Field id="salary-deduction" label="Deduction" error={errors.deduction}>
          <input id="salary-deduction" inputMode="decimal" value={form.deduction} placeholder="0" disabled={saving} onChange={(event) => change("deduction", event.target.value)} />
        </Field>
        {form.status === "paid" ? (
          <>
            <Field id="salary-paid-on" label="Payment date" required error={errors.paidOn}>
              <input id="salary-paid-on" type="date" value={form.paidOn} disabled={saving} onChange={(event) => change("paidOn", event.target.value)} />
            </Field>
            <Field id="salary-method" label="Payment method" required error={errors.paymentMethod}>
              <select id="salary-method" value={form.paymentMethod} disabled={saving} onChange={(event) => change("paymentMethod", event.target.value)}>
                <option value="">Choose a method</option>
                {SALARY_PAYMENT_METHODS.map(([value, label]) => (
                  <option key={value} value={value}>{label}</option>
                ))}
              </select>
            </Field>
          </>
        ) : null}
        <Field id="salary-notes" label="Notes" error={errors.notes} className="span-2">
          <textarea id="salary-notes" maxLength={1000} value={form.notes} disabled={saving} onChange={(event) => change("notes", event.target.value)} />
        </Field>
      </div>
      <p className="stat-hint">Net salary {net == null ? "—" : formatInr(net)}. This preview is not saved; the database calculates the stored net.</p>
      {errors.form ? <p className="form-banner">{errors.form}</p> : null}
      <div className="form-actions">
        <PrimaryButton type="submit" disabled={saving}>{saving ? "Saving…" : submitLabel}</PrimaryButton>
        <button type="button" className="btn btn-secondary" onClick={onCancel} disabled={saving}>Cancel</button>
      </div>
    </form>
  )
}

function employeeChoice(employee) {
  const name = String(employee.full_name || "").trim() || String(employee.email || "").trim() || "Unnamed employee"
  return employee.status === "inactive" ? `${name} (Inactive)` : name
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
