import { useEffect, useMemo, useRef, useState } from "react"
import ActionMenu from "../components/ActionMenu.jsx"
import SalaryForm from "../components/salary/SalaryForm.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import Modal from "../components/Modal.jsx"
import TableRegion from "../components/TableRegion.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import SearchInput from "../components/SearchInput.jsx"
import StatCard from "../components/StatCard.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { IconPayments } from "../components/icons.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import {
  cancelSalaryRecord,
  createSalaryRecord,
  fetchSalaryEmployees,
  fetchSalaryRecords,
  markSalaryPaid,
  scheduleSalaryRecord,
  updateSalaryNotes,
  updateSalaryRecord,
} from "../lib/salaryApi.js"
import {
  SALARY_PAY_TYPES,
  SALARY_PAYMENT_METHODS,
  emptySalaryForm,
  salaryFormFromRow,
  salaryPayTypeLabel,
  salaryPaymentMethodLabel,
  salaryStatusLabel,
  validateSalaryForm,
  validateSalaryNotes,
} from "../lib/salaryValidation.js"
import { formatDate, formatInr } from "../utils/format.js"

const STATUS_FILTERS = [
  ["all", "All statuses"],
  ["pending", "Pending"],
  ["scheduled", "Scheduled"],
  ["paid", "Paid"],
  ["cancelled", "Cancelled"],
]

export default function SalaryAdminPage() {
  const toast = useToast()
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [employees, setEmployees] = useState({ rows: [], status: "loading", message: "" })
  const [query, setQuery] = useState("")
  const [status, setStatus] = useState("all")
  const [payType, setPayType] = useState("all")
  const [month, setMonth] = useState("")
  const [editor, setEditor] = useState(null)
  const [form, setForm] = useState(emptySalaryForm)
  const [errors, setErrors] = useState({})
  const [payment, setPayment] = useState({ paidOn: "", paymentMethod: "" })
  const [saving, setSaving] = useState(false)
  const [notice, setNotice] = useState({ tone: "", text: "" })
  const saveLock = useRef(false)
  usePageTitle("Salary & Payments")

  function reload() {
    setResult((current) => ({ ...current, status: "loading" }))
    fetchSalaryRecords().then(setResult)
  }

  useEffect(() => {
    let active = true
    Promise.all([fetchSalaryRecords(), fetchSalaryEmployees()]).then(([records, people]) => {
      if (!active) return
      setResult(records)
      setEmployees(people)
    })
    return () => {
      active = false
    }
  }, [])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    return result.rows.filter((row) => {
      if (status !== "all" && row.status !== status) return false
      if (payType !== "all" && row.pay_type !== payType) return false
      if (month && String(row.period_start || "").slice(0, 7) !== month) return false
      if (!needle) return true
      const haystack = `${recordName(row)} ${recordEmail(row)}`.toLowerCase()
      return haystack.includes(needle)
    })
  }, [month, payType, query, result.rows, status])

  const summary = useMemo(() => summarize(result.rows), [result.rows])
  const filtered = Boolean(query.trim()) || status !== "all" || payType !== "all" || Boolean(month)
  const isLoading = result.status === "loading"
  const isError = result.status === "error" || result.status === "missing"
  const capped = result.status === "ready" && result.rows.length === 200

  function updateForm(patch) {
    setForm((current) => ({ ...current, ...patch }))
  }

  function openCreate() {
    if (saveLock.current) return
    setNotice({ tone: "", text: "" })
    setErrors({})
    setForm(emptySalaryForm())
    setEditor({ mode: "create" })
  }

  function openEdit(row) {
    if (saveLock.current || row.status === "cancelled") return
    setNotice({ tone: "", text: "" })
    setErrors({})
    setForm(salaryFormFromRow(row))
    setEditor({ mode: row.status === "paid" ? "notes" : "edit", row })
  }

  function openAction(kind, row) {
    if (saveLock.current) return
    setNotice({ tone: "", text: "" })
    setErrors({})
    setPayment({ paidOn: "", paymentMethod: "" })
    setEditor({ mode: kind, row })
  }

  function closeEditor() {
    if (saveLock.current) return
    setEditor(null)
    setErrors({})
  }

  async function submitSalary(event) {
    event.preventDefault()
    if (saveLock.current || !editor || (editor.mode !== "create" && editor.mode !== "edit" && editor.mode !== "notes")) return
    if (editor.mode === "notes") {
      const notesError = validateSalaryNotes(form.notes)
      if (notesError) {
        setErrors({ notes: notesError })
        return
      }
    } else {
      const nextErrors = validateSalaryForm(form)
      setErrors(nextErrors)
      if (Object.keys(nextErrors).length > 0) return
    }
    saveLock.current = true
    setSaving(true)
    setErrors({})
    try {
      const saved = editor.mode === "create"
        ? await createSalaryRecord(form)
        : editor.mode === "notes"
          ? await updateSalaryNotes(editor.row.id, form.notes)
          : await updateSalaryRecord(editor.row.id, form)
      if (!saved.ok) {
        setErrors(saved.errors ? { ...saved.errors, form: saved.message } : { form: saved.message || "The salary record could not be saved." })
        return
      }
      const text = editor.mode === "create" ? "Salary record saved." : editor.mode === "notes" ? "Salary notes saved." : "Salary record updated."
      setEditor(null)
      setNotice({ tone: "success", text })
      toast.success(text)
      reload()
    } catch {
      setErrors({ form: "The salary record could not be saved." })
    } finally {
      saveLock.current = false
      setSaving(false)
    }
  }

  async function confirmSchedule() {
    if (saveLock.current || editor?.mode !== "schedule") return
    await runAction(() => scheduleSalaryRecord(editor.row.id), "Salary payment scheduled.")
  }

  async function confirmCancel() {
    if (saveLock.current || editor?.mode !== "cancel") return
    await runAction(() => cancelSalaryRecord(editor.row.id), "Salary record cancelled. It remains in the history.")
  }

  async function confirmPaid(event) {
    event.preventDefault()
    if (saveLock.current || editor?.mode !== "pay") return
    const nextErrors = {}
    if (!/^\d{4}-\d{2}-\d{2}$/.test(payment.paidOn)) nextErrors.paidOn = "Choose the date this salary was paid."
    if (!SALARY_PAYMENT_METHODS.some(([value]) => value === payment.paymentMethod)) nextErrors.paymentMethod = "Choose a payment method."
    setErrors(nextErrors)
    if (Object.keys(nextErrors).length > 0) return
    await runAction(
      () => markSalaryPaid(editor.row.id, payment.paidOn, payment.paymentMethod),
      "Salary record marked paid.",
    )
  }

  async function runAction(action, success) {
    saveLock.current = true
    setSaving(true)
    setNotice({ tone: "", text: "" })
    try {
      const saved = await action()
      if (!saved.ok) {
        setErrors(saved.errors ? { ...saved.errors, form: saved.message } : { form: saved.message || "The salary record could not be saved." })
        return
      }
      setEditor(null)
      setNotice({ tone: "success", text: success })
      toast.success(success)
      reload()
    } catch {
      setErrors({ form: "The salary record could not be saved." })
    } finally {
      saveLock.current = false
      setSaving(false)
    }
  }

  return (
    <div className="stack">
      <PageHeader
        title="Salary & Payments"
        subtitle="Salary records for employees. Invoice payments and expenses stay separate."
        actions={<PrimaryButton onClick={openCreate}>Add salary record</PrimaryButton>}
      />
      {notice.text && !editor ? <p className={notice.tone === "success" ? "save-note" : "form-banner"}>{notice.text}</p> : null}
      <section className="stat-grid" aria-label="Salary summary">
        <StatCard icon={<IconPayments />} label="Salary records" value={summaryValue(result, summary.total)} hint={summaryHint(capped, "Includes cancelled records")} />
        <StatCard icon={<IconPayments />} label="Pending" value={summaryValue(result, summary.pending)} hint={summaryHint(capped, "Status is pending")} />
        <StatCard icon={<IconPayments />} label="Scheduled" value={summaryValue(result, summary.scheduled)} hint={summaryHint(capped, "Status is scheduled")} />
        <StatCard icon={<IconPayments />} label="Paid" value={summaryValue(result, summary.paid)} hint={summaryHint(capped, "Status is paid")} />
        <StatCard icon={<IconPayments />} label="Total paid" value={result.status === "ready" ? formatInr(summary.paidAmount) : "…"} hint={summaryHint(capped, "Net amount of paid records")} />
      </section>
      <div className="toolbar">
        <SearchInput id="salary-search" label="Search salary records" value={query} onChange={setQuery} placeholder="Search by employee name or email" />
        <div className="filter">
          <label className="sr-only" htmlFor="salary-status-filter">Status</label>
          <select id="salary-status-filter" value={status} onChange={(event) => setStatus(event.target.value)}>
            {STATUS_FILTERS.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </div>
        <div className="filter">
          <label className="sr-only" htmlFor="salary-type-filter">Compensation type</label>
          <select id="salary-type-filter" value={payType} onChange={(event) => setPayType(event.target.value)}>
            <option value="all">All types</option>
            {SALARY_PAY_TYPES.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </div>
        <div className="filter">
          <label className="sr-only" htmlFor="salary-month-filter">Period month</label>
          <input id="salary-month-filter" type="month" value={month} onChange={(event) => setMonth(event.target.value)} />
        </div>
        {filtered ? (
          <button type="button" className="btn btn-ghost" onClick={() => { setQuery(""); setStatus("all"); setPayType("all"); setMonth("") }}>
            Clear filters
          </button>
        ) : null}
      </div>
      {employees.status === "error" || employees.status === "missing" ? <p className="form-banner">{employees.message || "Employees could not be loaded."}</p> : null}
      {result.status === "ready" ? <p className="stat-hint">{visible.length} of {result.rows.length} salary records</p> : null}
      {isLoading ? <LoadingState label="Loading salary records" /> : null}
      {isError ? (
        <div className="card card-pad">
          <ErrorState title="Salary records could not be loaded" text={result.message || "The salary list could not be loaded."} />
        </div>
      ) : null}
      {result.status === "ready" && visible.length === 0 ? (
        <div className="card card-pad">
          <EmptyState
            title={filtered ? "No matches" : "No salary records yet"}
            text={filtered ? "Nothing in the loaded salary records matches that search or filter." : "Salary records you save here are stored in Supabase."}
          />
        </div>
      ) : null}
      {result.status === "ready" && visible.length > 0 ? <SalaryList rows={visible} onEdit={openEdit} onAction={openAction} /> : null}
      {capped ? <p className="stat-hint">Showing the latest 200 salary records. Totals above use this same list.</p> : null}
      {editor?.mode === "create" || editor?.mode === "edit" || editor?.mode === "notes" ? (
        <Modal
          title={editor.mode === "create" ? "Add salary record" : editor.mode === "notes" ? "Edit salary notes" : "Edit salary record"}
          subtitle={editor.mode === "notes" ? recordName(editor.row) : "Amounts are stored in rupees. The database calculates the net."}
          onClose={closeEditor}
        >
          <SalaryForm
            form={form}
            errors={errors}
            employees={employees.rows}
            saving={saving}
            mode={editor.mode}
            submitLabel={editor.mode === "create" ? "Save salary record" : "Save changes"}
            onChange={updateForm}
            onSubmit={submitSalary}
            onCancel={closeEditor}
          />
        </Modal>
      ) : null}
      {editor?.mode === "schedule" ? (
        <Modal title="Schedule salary payment" subtitle={`${recordName(editor.row)} stays unpaid until you mark it paid.`} onClose={closeEditor}>
          {errors.form ? <p className="form-banner">{errors.form}</p> : null}
          <div className="form-actions">
            <PrimaryButton onClick={confirmSchedule} disabled={saving}>{saving ? "Saving…" : "Schedule payment"}</PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={closeEditor}>Cancel</button>
          </div>
        </Modal>
      ) : null}
      {editor?.mode === "cancel" ? (
        <Modal title="Cancel salary record" subtitle={`${recordName(editor.row)} will stay in the history. The period can be used again.`} onClose={closeEditor}>
          {errors.form ? <p className="form-banner">{errors.form}</p> : null}
          <div className="form-actions">
            <PrimaryButton onClick={confirmCancel} disabled={saving}>{saving ? "Saving…" : "Cancel salary record"}</PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={closeEditor}>Keep record</button>
          </div>
        </Modal>
      ) : null}
      {editor?.mode === "pay" ? (
        <Modal title="Mark salary paid" subtitle={recordName(editor.row)} onClose={closeEditor}>
          <form className="stack" onSubmit={confirmPaid} noValidate>
            <div className="form-grid">
              <div className={`field ${errors.paidOn ? "has-error" : ""}`.trim()}>
                <label htmlFor="mark-paid-date">Payment date <span className="req">*</span></label>
                <input id="mark-paid-date" type="date" value={payment.paidOn} disabled={saving} onChange={(event) => setPayment((current) => ({ ...current, paidOn: event.target.value }))} />
                {errors.paidOn ? <p className="field-error">{errors.paidOn}</p> : null}
              </div>
              <div className={`field ${errors.paymentMethod ? "has-error" : ""}`.trim()}>
                <label htmlFor="mark-paid-method">Payment method <span className="req">*</span></label>
                <select id="mark-paid-method" value={payment.paymentMethod} disabled={saving} onChange={(event) => setPayment((current) => ({ ...current, paymentMethod: event.target.value }))}>
                  <option value="">Choose a method</option>
                  {SALARY_PAYMENT_METHODS.map(([value, label]) => (
                    <option key={value} value={value}>{label}</option>
                  ))}
                </select>
                {errors.paymentMethod ? <p className="field-error">{errors.paymentMethod}</p> : null}
              </div>
            </div>
            {errors.form ? <p className="form-banner">{errors.form}</p> : null}
            <div className="form-actions">
              <PrimaryButton type="submit" disabled={saving}>{saving ? "Saving…" : "Mark paid"}</PrimaryButton>
              <button type="button" className="btn btn-secondary" disabled={saving} onClick={closeEditor}>Cancel</button>
            </div>
          </form>
        </Modal>
      ) : null}
    </div>
  )
}

function SalaryList({ rows, onEdit, onAction }) {
  return (
    <>
      <div className="only-cards">
        {rows.map((row) => (
          <article key={row.id} className="card record-card">
            <div className="section-title">
              <h2>{recordName(row)}</h2>
              <strong>{formatInr(row.net_amount)}</strong>
            </div>
            <p>{recordEmail(row) || "No email stored"}</p>
            <p>{salaryPayTypeLabel(row.pay_type)} · {periodLabel(row)}</p>
            <p>Gross {formatInr(row.gross_amount)} · Bonus {formatInr(row.bonus)} · Deduction {formatInr(row.deduction)}</p>
            <p><StatusBadge status={salaryStatusLabel(row.status)} /></p>
            {row.status === "paid" ? <p>Paid {row.paid_on ? formatDate(row.paid_on) : "No date stored"} · {salaryPaymentMethodLabel(row.payment_method)}</p> : null}
            <p>Created {row.created_at ? formatDate(row.created_at) : "No date stored"}</p>
            <SalaryActions row={row} onEdit={onEdit} onAction={onAction} />
          </article>
        ))}
      </div>
      <TableRegion label="Salary table">
        <table className="data">
          <thead>
            <tr>
              <th>Employee</th>
              <th>Type</th>
              <th>Period</th>
              <th>Gross</th>
              <th className="col-secondary">Bonus</th>
              <th className="col-secondary">Deduction</th>
              <th>Net</th>
              <th>Status</th>
              <th>Payment</th>
              <th className="col-secondary">Created</th>
              <th className="col-actions">Actions</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((row) => (
              <tr key={row.id}>
                <td>
                  <span className="strong">{recordName(row)}</span>
                  <span className="cell-note">{recordEmail(row) || "No email stored"}</span>
                </td>
                <td>{salaryPayTypeLabel(row.pay_type)}</td>
                <td className="period-cell">{periodLabel(row)}</td>
                <td>{formatInr(row.gross_amount)}</td>
                <td className="col-secondary">{formatInr(row.bonus)}</td>
                <td className="col-secondary">{formatInr(row.deduction)}</td>
                <td>{formatInr(row.net_amount)}</td>
                <td><StatusBadge status={salaryStatusLabel(row.status)} /></td>
                <td>{row.status === "paid" ? `${row.paid_on ? formatDate(row.paid_on) : "No date"} · ${salaryPaymentMethodLabel(row.payment_method)}` : "—"}</td>
                <td className="col-secondary">{row.created_at ? formatDate(row.created_at) : "—"}</td>
                <td className="col-actions"><SalaryTableActions row={row} onEdit={onEdit} onAction={onAction} /></td>
              </tr>
            ))}
          </tbody>
        </table>
      </TableRegion>
    </>
  )
}

function SalaryActions({ row, onEdit, onAction }) {
  if (row.status === "cancelled") return <span className="cell-note">No actions</span>
  return (
    <div className="card-actions">
      <button type="button" className="btn btn-secondary" onClick={() => onEdit(row)}>{row.status === "paid" ? "Edit notes" : "Edit"}</button>
      {row.status === "pending" ? <button type="button" className="btn btn-secondary" onClick={() => onAction("schedule", row)}>Schedule</button> : null}
      {row.status === "pending" || row.status === "scheduled" ? <button type="button" className="btn btn-secondary" onClick={() => onAction("pay", row)}>Mark paid</button> : null}
      {row.status === "pending" || row.status === "scheduled" ? <button type="button" className="btn btn-ghost" onClick={() => onAction("cancel", row)}>Cancel</button> : null}
    </div>
  )
}

function SalaryTableActions({ row, onEdit, onAction }) {
  if (row.status === "cancelled") return <span className="cell-note">No actions</span>
  return (
    <div className="table-actions">
      <button type="button" className="btn btn-secondary btn-sm" onClick={() => onEdit(row)}>{row.status === "paid" ? "Edit notes" : "Edit"}</button>
      <ActionMenu
        label="More"
        items={[
          row.status === "pending" ? { id: "schedule", label: "Schedule", onSelect: () => onAction("schedule", row) } : null,
          row.status === "pending" || row.status === "scheduled" ? { id: "pay", label: "Mark paid", onSelect: () => onAction("pay", row) } : null,
          row.status === "pending" || row.status === "scheduled" ? { id: "cancel", label: "Cancel", tone: "danger", onSelect: () => onAction("cancel", row) } : null,
        ]}
      />
    </div>
  )
}

function summarize(rows) {
  let pending = 0
  let scheduled = 0
  let paid = 0
  let paidCents = 0
  for (const row of rows) {
    if (row.status === "pending") pending += 1
    else if (row.status === "scheduled") scheduled += 1
    else if (row.status === "paid") {
      paid += 1
      const cents = Math.round(Number(row.net_amount) * 100)
      if (Number.isFinite(cents)) paidCents += cents
    }
  }
  return { total: rows.length, pending, scheduled, paid, paidAmount: paidCents / 100 }
}

function summaryValue(result, value) {
  if (result.status === "loading") return "…"
  if (result.status !== "ready") return "No data available"
  return String(value)
}

function summaryHint(capped, readyHint) {
  return capped ? `${readyHint}. Latest 200 records.` : readyHint
}

function recordName(row) {
  const profile = row.employee?.profile
  const name = String(profile?.full_name || "").trim()
  if (name) return name
  const email = String(profile?.email || "").trim()
  return email || "Unnamed employee"
}

function recordEmail(row) {
  return String(row.employee?.profile?.email || "").trim()
}

function periodLabel(row) {
  const start = row.period_start ? formatDate(row.period_start) : "No start"
  const end = row.period_end ? formatDate(row.period_end) : "No end"
  return `${start} – ${end}`
}
