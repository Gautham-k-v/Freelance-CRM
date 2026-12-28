import { useEffect, useMemo, useRef, useState } from "react"
import ExpenseForm from "../components/expenses/ExpenseForm.jsx"
import EmptyState from "../components/EmptyState.jsx"
import ErrorState from "../components/ErrorState.jsx"
import LoadingState from "../components/LoadingState.jsx"
import Modal from "../components/Modal.jsx"
import TableRegion from "../components/TableRegion.jsx"
import PageHeader from "../components/PageHeader.jsx"
import PrimaryButton from "../components/PrimaryButton.jsx"
import SearchInput from "../components/SearchInput.jsx"
import { useToast } from "../context/ToastContext.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { deleteExpense, fetchExpenses, saveExpense } from "../lib/expensesApi.js"
import {
  EXPENSE_CATEGORIES,
  categoryLabel,
  emptyExpenseForm,
  expenseFormFromRow,
  paymentMethodLabel,
  validateExpenseForm,
} from "../lib/expenseValidation.js"
import { formatDate, formatInr } from "../utils/format.js"

export default function ExpensesAdminPage() {
  const toast = useToast()
  const [result, setResult] = useState({ rows: [], status: "loading", message: "" })
  const [query, setQuery] = useState("")
  const [category, setCategory] = useState("all")
  const [editor, setEditor] = useState(null)
  const [form, setForm] = useState(emptyExpenseForm)
  const [errors, setErrors] = useState({})
  const [removing, setRemoving] = useState(null)
  const [saving, setSaving] = useState(false)
  const [notice, setNotice] = useState({ tone: "", text: "" })
  const saveLock = useRef(false)
  usePageTitle("Expenses")

  function reload() {
    setResult((current) => ({ ...current, status: "loading" }))
    fetchExpenses().then(setResult)
  }

  useEffect(() => {
    let active = true
    fetchExpenses().then((next) => {
      if (active) setResult(next)
    })
    return () => {
      active = false
    }
  }, [])

  const visible = useMemo(() => {
    const needle = query.trim().toLowerCase()
    return result.rows.filter((row) => {
      if (category !== "all" && row.category !== category) return false
      if (!needle) return true
      const haystack = `${row.title || ""} ${row.description || ""}`.toLowerCase()
      return haystack.includes(needle)
    })
  }, [category, query, result.rows])

  const filtered = Boolean(query.trim()) || category !== "all"
  const isLoading = result.status === "loading"
  const isError = result.status === "error" || result.status === "missing"

  function openCreate() {
    setNotice({ tone: "", text: "" })
    setErrors({})
    setForm(emptyExpenseForm())
    setEditor({ mode: "create" })
  }

  function openEdit(row) {
    setNotice({ tone: "", text: "" })
    setErrors({})
    setForm(expenseFormFromRow(row))
    setEditor({ mode: "edit", expense: row })
  }

  function closeEditor() {
    if (saveLock.current) return
    setEditor(null)
    setErrors({})
  }

  async function submitExpense(event) {
    event.preventDefault()
    if (saveLock.current || !editor) return
    const nextErrors = validateExpenseForm(form)
    setErrors(nextErrors)
    if (Object.keys(nextErrors).length > 0) return
    saveLock.current = true
    setSaving(true)
    setErrors({})
    try {
      const saved = await saveExpense(form, editor.expense?.id)
      if (!saved.ok) {
        setErrors({ form: saved.message || "The expense could not be saved." })
        return
      }
      setEditor(null)
      setNotice({ tone: "success", text: editor.mode === "edit" ? "Expense updated." : "Expense saved." })
      toast.success(editor.mode === "edit" ? "Expense updated." : "Expense saved.")
      reload()
    } catch {
      setErrors({ form: "The expense could not be saved." })
    } finally {
      saveLock.current = false
      setSaving(false)
    }
  }

  async function confirmDelete() {
    if (saveLock.current || !removing) return
    saveLock.current = true
    setSaving(true)
    setNotice({ tone: "", text: "" })
    try {
      const removed = await deleteExpense(removing.id)
      if (!removed.ok) {
        setNotice({ tone: "error", text: removed.message || "The expense could not be deleted." })
        return
      }
      setRemoving(null)
      setNotice({ tone: "success", text: "Expense deleted." })
      toast.success("Expense deleted.")
      reload()
    } catch {
      setNotice({ tone: "error", text: "The expense could not be deleted." })
    } finally {
      saveLock.current = false
      setSaving(false)
    }
  }

  return (
    <div className="stack">
      <PageHeader
        title="Expenses"
        subtitle="Studio expenses stored in Supabase."
        actions={<PrimaryButton onClick={openCreate}>Add expense</PrimaryButton>}
      />
      {notice.text && !editor && !removing ? (
        <p className={notice.tone === "success" ? "save-note" : "form-banner"}>{notice.text}</p>
      ) : null}
      <div className="toolbar">
        <SearchInput id="expense-search" label="Search expenses" value={query} onChange={setQuery} placeholder="Search by title or description" />
        <div className="filter">
          <label className="sr-only" htmlFor="expense-category-filter">Category</label>
          <select id="expense-category-filter" value={category} onChange={(event) => setCategory(event.target.value)}>
            <option value="all">All categories</option>
            {EXPENSE_CATEGORIES.map(([value, label]) => (
              <option key={value} value={value}>{label}</option>
            ))}
          </select>
        </div>
        {filtered ? (
          <button type="button" className="btn btn-ghost" onClick={() => { setQuery(""); setCategory("all") }}>
            Clear filters
          </button>
        ) : null}
      </div>
      {result.status === "ready" ? <p className="stat-hint">{visible.length} of {result.rows.length} expenses</p> : null}
      {isLoading ? <LoadingState label="Loading expenses" /> : null}
      {isError ? (
        <div className="card card-pad">
          <ErrorState title="Expenses could not be loaded" text={result.message || "The expense list could not be loaded."} />
        </div>
      ) : null}
      {result.status === "ready" && visible.length === 0 ? (
        <div className="card card-pad">
          <EmptyState
            title={filtered ? "No matches" : "No expenses yet"}
            text={filtered ? "Nothing in the loaded expenses matches that search or category." : "Expenses you save here are stored in Supabase."}
          />
        </div>
      ) : null}
      {result.status === "ready" && visible.length > 0 ? (
        <ExpenseList rows={visible} onEdit={openEdit} onDelete={(row) => { setNotice({ tone: "", text: "" }); setRemoving(row) }} />
      ) : null}
      {result.status === "ready" && result.rows.length === 200 ? (
        <p className="stat-hint">Showing the 200 newest expenses by date.</p>
      ) : null}
      {editor ? (
        <Modal
          title={editor.mode === "edit" ? "Edit expense" : "Add expense"}
          subtitle="The amount is stored in rupees. The database records who created the expense."
          onClose={closeEditor}
        >
          <ExpenseForm
            form={form}
            errors={errors}
            saving={saving}
            submitLabel={editor.mode === "edit" ? "Save changes" : "Save expense"}
            onChange={(key, value) => setForm((current) => ({ ...current, [key]: value }))}
            onSubmit={submitExpense}
            onCancel={closeEditor}
          />
        </Modal>
      ) : null}
      {removing ? (
        <Modal title="Delete expense" subtitle={`“${removing.title}” will be removed.`} onClose={() => { if (!saving) setRemoving(null) }}>
          {notice.tone === "error" && notice.text ? <p className="form-banner">{notice.text}</p> : null}
          <div className="form-actions">
            <PrimaryButton onClick={confirmDelete} disabled={saving}>{saving ? "Deleting…" : "Delete expense"}</PrimaryButton>
            <button type="button" className="btn btn-secondary" disabled={saving} onClick={() => setRemoving(null)}>Cancel</button>
          </div>
        </Modal>
      ) : null}
    </div>
  )
}

function ExpenseList({ rows, onEdit, onDelete }) {
  return (
    <>
      <div className="only-cards">
        {rows.map((row) => (
          <article key={row.id} className="card record-card">
            <div className="section-title">
              <h2>{row.title}</h2>
              <strong>{formatInr(row.amount)}</strong>
            </div>
            <p>{categoryLabel(row.category)}</p>
            <p>{row.expense_date ? formatDate(row.expense_date) : "No date stored"}</p>
            <p>{paymentMethodLabel(row.payment_method)}</p>
            {row.description ? <p>{row.description}</p> : null}
            <ExpenseActions row={row} onEdit={onEdit} onDelete={onDelete} />
          </article>
        ))}
      </div>
      <TableRegion label="Expenses table">
        <table className="data">
          <thead>
            <tr>
              <th>Title</th>
              <th>Category</th>
              <th>Amount</th>
              <th>Date</th>
              <th className="col-secondary">Method</th>
              <th className="col-actions">Actions</th>
            </tr>
          </thead>
          <tbody>
            {rows.map((row) => (
              <tr key={row.id}>
                <td>
                  <span className="strong">{row.title}</span>
                  {row.description ? <span className="cell-note">{row.description}</span> : null}
                </td>
                <td>{categoryLabel(row.category)}</td>
                <td>{formatInr(row.amount)}</td>
                <td>{row.expense_date ? formatDate(row.expense_date) : "—"}</td>
                <td className="col-secondary">{paymentMethodLabel(row.payment_method)}</td>
                <td className="col-actions"><ExpenseActions row={row} onEdit={onEdit} onDelete={onDelete} /></td>
              </tr>
            ))}
          </tbody>
        </table>
      </TableRegion>
    </>
  )
}

function ExpenseActions({ row, onEdit, onDelete }) {
  return (
    <div className="card-actions">
      <button type="button" className="btn btn-secondary" onClick={() => onEdit(row)}>Edit</button>
      <button type="button" className="btn btn-ghost" onClick={() => onDelete(row)}>Delete</button>
    </div>
  )
}
