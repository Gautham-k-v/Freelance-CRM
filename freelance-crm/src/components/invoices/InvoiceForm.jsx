import PrimaryButton from "../PrimaryButton.jsx"
import { formatInr } from "../../utils/format.js"

export default function InvoiceForm({
  form,
  errors,
  saving,
  clients,
  projects,
  preview,
  onChange,
  onItemChange,
  onAddItem,
  onRemoveItem,
  onSubmit,
  onCancel,
  invoiceNumber = "",
  submitLabel = "Save draft",
  projectNote = "",
  taxLabel = "Tax",
  taxNotice = "",
}) {
  const clientsReady = clients.status === "ready"
  const projectsLoading = Boolean(form.clientUserId) && projects.status === "loading"
  const blocked = saving || !clientsReady || projectsLoading

  return (
    <form className="stack" onSubmit={onSubmit}>
      {errors.form ? <div className="form-banner">{errors.form}</div> : null}
      {clients.status === "error" ? <div className="form-banner">{clients.message}</div> : null}
      {clientsReady && clients.rows.length === 0 ? <div className="form-banner">Add a client before creating an invoice.</div> : null}
      <div className="form-grid">
        {invoiceNumber ? (
          <div className="field span-2">
            <p className="stat-hint">Invoice number</p>
            <strong>{invoiceNumber}</strong>
          </div>
        ) : null}
        <Field id="invoice-client" label="Client" required error={errors.clientUserId} className="span-2">
          <select id="invoice-client" value={form.clientUserId} disabled={blocked || clients.rows.length === 0} onChange={(event) => onChange("clientUserId", event.target.value)}>
            <option value="">{clients.status === "loading" ? "Loading clients…" : "Choose a client"}</option>
            {clients.rows.map((client) => (
              <option key={client.user_id} value={client.user_id}>{clientLabel(client)}</option>
            ))}
          </select>
        </Field>
        <Field id="invoice-project" label="Project" error={errors.projectId} className="span-2">
          <select id="invoice-project" value={form.projectId} disabled={blocked || !form.clientUserId} onChange={(event) => onChange("projectId", event.target.value)}>
            <option value="">{projectsLoading ? "Loading projects…" : "No project"}</option>
            {projects.rows.map((project) => (
              <option key={project.id} value={project.id}>{project.name || "Untitled project"}</option>
            ))}
          </select>
          <p className="stat-hint">{projectHint(form.clientUserId, projects)}</p>
          {projectNote ? <p className="field-error">{projectNote}</p> : null}
        </Field>
        <Field id="invoice-issue-date" label="Issue date" required error={errors.issueDate}>
          <input id="invoice-issue-date" type="date" value={form.issueDate} disabled={saving} onChange={(event) => onChange("issueDate", event.target.value)} />
        </Field>
        <Field id="invoice-due-date" label="Due date" required error={errors.dueDate}>
          <input id="invoice-due-date" type="date" value={form.dueDate} disabled={saving} onChange={(event) => onChange("dueDate", event.target.value)} />
        </Field>
        <Field id="invoice-tax" label={`${taxLabel} rate (%)`} required error={errors.taxRate}>
          <input id="invoice-tax" inputMode="decimal" value={form.taxRate} disabled={saving} onChange={(event) => onChange("taxRate", event.target.value)} />
          {taxNotice ? <p className="stat-hint">{taxNotice}</p> : null}
        </Field>
      </div>

      <section className="stack" aria-label="Line items">
        <div className="section-title">
          <h2>Line items</h2>
          <button type="button" className="btn btn-secondary" disabled={saving} onClick={onAddItem}>Add line</button>
        </div>
        {errors.items ? <p className="field-error">{errors.items}</p> : null}
        {form.items.map((item, index) => {
          const lineErrors = errors.lines?.[item.key] || {}
          const lineTotal = preview.lines.find((line) => line.key === item.key)?.lineTotal
          return (
            <div className="card card-pad stack" key={item.key}>
              <div className="form-grid">
                <Field id={`invoice-line-description-${item.key}`} label={`Description ${index + 1}`} required error={lineErrors.description} className="span-2">
                  <input id={`invoice-line-description-${item.key}`} value={item.description} maxLength={500} disabled={saving} onChange={(event) => onItemChange(item.key, "description", event.target.value)} />
                </Field>
                <Field id={`invoice-line-quantity-${item.key}`} label="Quantity" required error={lineErrors.quantity}>
                  <input id={`invoice-line-quantity-${item.key}`} inputMode="decimal" value={item.quantity} disabled={saving} onChange={(event) => onItemChange(item.key, "quantity", event.target.value)} />
                </Field>
                <Field id={`invoice-line-price-${item.key}`} label="Unit price" required error={lineErrors.unitPrice}>
                  <input id={`invoice-line-price-${item.key}`} inputMode="decimal" value={item.unitPrice} disabled={saving} onChange={(event) => onItemChange(item.key, "unitPrice", event.target.value)} />
                </Field>
                <div className="field span-2">
                  <p className="stat-hint">Line total</p>
                  <strong>{lineTotal == null ? "—" : formatInr(lineTotal)}</strong>
                </div>
              </div>
              <div className="form-actions">
                <button type="button" className="btn btn-ghost" disabled={saving || form.items.length === 1} onClick={() => onRemoveItem(item.key)}>Remove line</button>
              </div>
            </div>
          )
        })}
      </section>

      <section className="card card-pad" aria-label="Invoice preview">
        <dl className="meta-grid">
          <div><dt>Subtotal</dt><dd>{preview.subtotal == null ? "—" : formatInr(preview.subtotal)}</dd></div>
          <div><dt>{taxLabel}</dt><dd>{preview.taxAmount == null ? "—" : formatInr(preview.taxAmount)}</dd></div>
          <div><dt>Total</dt><dd>{preview.total == null ? "—" : formatInr(preview.total)}</dd></div>
        </dl>
        <p className="stat-hint">These amounts use the same two-decimal rounding the database stores.</p>
      </section>

      <Field id="invoice-notes" label="Notes">
        <textarea id="invoice-notes" rows={3} value={form.notes} disabled={saving} onChange={(event) => onChange("notes", event.target.value)} />
      </Field>

      <div className="form-actions">
        <button type="button" className="btn btn-secondary" disabled={saving} onClick={onCancel}>Cancel</button>
        <PrimaryButton type="submit" disabled={blocked || clients.rows.length === 0}>{saving ? "Saving…" : submitLabel}</PrimaryButton>
      </div>
    </form>
  )
}

function clientLabel(client) {
  const name = client.profile?.full_name || "Unnamed client"
  return client.profile?.email ? `${name} · ${client.profile.email}` : name
}

function projectHint(clientUserId, projects) {
  if (!clientUserId) return "Choose a client to see that client's projects."
  if (projects.status === "loading") return "Loading projects for this client."
  if (projects.status === "error") return projects.message
  if (projects.rows.length === 0) return "This client has no linked projects. The invoice can be saved without one."
  return "Only projects linked to the selected client are listed."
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
