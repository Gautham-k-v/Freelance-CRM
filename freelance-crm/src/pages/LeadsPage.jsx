import { useState } from "react"
import AddLeadLink from "../components/AddLeadLink.jsx"
import EmptyState from "../components/EmptyState.jsx"
import FilterDropdown from "../components/FilterDropdown.jsx"
import { IconInbox } from "../components/icons.jsx"
import LeadCard, { LeadActions } from "../components/LeadCard.jsx"
import PageHeader from "../components/PageHeader.jsx"
import SearchInput from "../components/SearchInput.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { useCrm } from "../context/CrmContext.jsx"
import { LEAD_STATUSES } from "../data/mockData.js"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { formatDate } from "../utils/format.js"

export default function LeadsPage() {
  const { leads, leadQuery, setLeadQuery, removeLead } = useCrm()
  const [status, setStatus] = useState("all")
  usePageTitle("Leads")

  const query = leadQuery.trim().toLowerCase()
  const filtered = leads.filter((lead) => {
    const haystack = [lead.name, lead.company, lead.email, lead.phone, lead.source].join(" ").toLowerCase()
    const matchesQuery = !query || haystack.includes(query)
    const matchesStatus = status === "all" || lead.status === status
    return matchesQuery && matchesStatus
  })

  const statusOptions = [
    { value: "all", label: "All statuses" },
    ...LEAD_STATUSES.map((item) => ({ value: item, label: item })),
  ]

  return (
    <div className="stack">
      <PageHeader
        title="Leads"
        subtitle="Track people who might become clients."
        actions={<AddLeadLink>Add lead</AddLeadLink>}
      />

      <div className="toolbar">
        <SearchInput
          id="leads-search"
          label="Search leads"
          value={leadQuery}
          onChange={setLeadQuery}
          placeholder="Search by name, company, or email"
        />
        <FilterDropdown
          id="leads-status"
          label="Filter by status"
          value={status}
          onChange={setStatus}
          options={statusOptions}
        />
      </div>

      {leads.length === 0 ? (
        <EmptyState
          icon={<IconInbox />}
          title="No leads yet"
          text="Leads you add will appear here, with their contact details, source, and status."
          action={<AddLeadLink>Add your first lead</AddLeadLink>}
        />
      ) : filtered.length === 0 ? (
        <div className="empty empty-compact">
          <h2>No matching leads</h2>
          <p>Try a different name, company, or status.</p>
          <button
            type="button"
            className="btn btn-secondary"
            onClick={() => {
              setLeadQuery("")
              setStatus("all")
            }}
          >
            Clear filters
          </button>
        </div>
      ) : (
        <>
          <p className="result-count" aria-live="polite">
            {filtered.length} {filtered.length === 1 ? "lead" : "leads"}
          </p>
          <div className="only-table card">
            <table className="data">
              <thead>
                <tr>
                  <th scope="col">Name</th>
                  <th scope="col">Company</th>
                  <th scope="col">Email</th>
                  <th scope="col">Phone</th>
                  <th scope="col">Source</th>
                  <th scope="col">Status</th>
                  <th scope="col">Date</th>
                  <th scope="col">
                    <span className="sr-only">Actions</span>
                  </th>
                </tr>
              </thead>
              <tbody>
                {filtered.map((lead) => (
                  <tr key={lead.id}>
                    <td>
                      <span className="strong">{lead.name}</span>
                      {lead.notes ? <span className="cell-note">{lead.notes}</span> : null}
                    </td>
                    <td>{lead.company || "—"}</td>
                    <td className="clip">{lead.email}</td>
                    <td className="nowrap">{lead.phone || "—"}</td>
                    <td>{lead.source}</td>
                    <td>
                      <StatusBadge status={lead.status} />
                    </td>
                    <td className="nowrap">{formatDate(lead.createdAt)}</td>
                    <td>
                      <LeadActions lead={lead} onRemove={removeLead} />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <div className="only-cards lead-list">
            {filtered.map((lead) => (
              <LeadCard key={lead.id} lead={lead} onRemove={removeLead} />
            ))}
          </div>
        </>
      )}
    </div>
  )
}
