import { useState } from "react"
import { Link } from "react-router-dom"
import PageHeader from "../components/PageHeader.jsx"
import SearchInput from "../components/SearchInput.jsx"
import StatusBadge from "../components/StatusBadge.jsx"
import { clients, paymentsForClient, projectsForClient, summarizePayments } from "../data/mockData.js"
import { usePageTitle } from "../hooks/usePageTitle.js"
import { formatMoney, initials } from "../utils/format.js"

const TONES = ["indigo", "teal", "amber", "sky"]

export default function ClientsPage() {
  const [query, setQuery] = useState("")
  usePageTitle("Clients")

  const needle = query.trim().toLowerCase()
  const rows = clients
    .map((client, index) => {
      const relatedPayments = paymentsForClient(client.id)
      const totals = summarizePayments(relatedPayments)
      return {
        client,
        tone: TONES[index % TONES.length],
        projects: projectsForClient(client.id).length,
        outstanding: totals.pending,
        billed: totals.total,
      }
    })
    .filter(({ client }) => {
      if (!needle) return true
      return [client.name, client.company, client.email, client.phone].join(" ").toLowerCase().includes(needle)
    })

  return (
    <div className="stack">
      <PageHeader title="Clients" subtitle="People and companies you are actively working with." />
      <div className="toolbar">
        <SearchInput
          id="clients-search"
          label="Search clients"
          value={query}
          onChange={setQuery}
          placeholder="Search by name, company, or email"
        />
      </div>

      {rows.length === 0 ? (
        <div className="empty empty-compact">
          <h2>No matching clients</h2>
          <p>Try a different name or company.</p>
          <button type="button" className="btn btn-secondary" onClick={() => setQuery("")}>
            Clear search
          </button>
        </div>
      ) : (
        <>
          <div className="only-table card">
            <table className="data">
              <thead>
                <tr>
                  <th scope="col">Client</th>
                  <th scope="col">Email</th>
                  <th scope="col">Phone</th>
                  <th scope="col">Projects</th>
                  <th scope="col">Outstanding</th>
                  <th scope="col">Status</th>
                </tr>
              </thead>
              <tbody>
                {rows.map(({ client, tone, projects, outstanding }) => (
                  <tr key={client.id}>
                    <td>
                      <Link className="person" to={`/clients/${client.id}`}>
                        <span className={`avatar ${tone}`}>{initials(client.name)}</span>
                        <span>
                          <span className="strong">{client.name}</span>
                          <span className="cell-note">{client.company}</span>
                        </span>
                      </Link>
                    </td>
                    <td className="clip">{client.email}</td>
                    <td className="nowrap">{client.phone}</td>
                    <td>{projects}</td>
                    <td>{formatMoney(outstanding)}</td>
                    <td>
                      <StatusBadge status={client.status} />
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <div className="only-cards lead-list">
            {rows.map(({ client, tone, projects, outstanding, billed }) => (
              <Link key={client.id} className="card record-card client-card" to={`/clients/${client.id}`}>
                <div className="card-top">
                  <div className="person">
                    <span className={`avatar ${tone}`}>{initials(client.name)}</span>
                    <span>
                      <h3>{client.name}</h3>
                      <p>{client.company}</p>
                    </span>
                  </div>
                  <StatusBadge status={client.status} />
                </div>
                <dl className="meta-grid">
                  <div>
                    <dt>Email</dt>
                    <dd className="wrap">{client.email}</dd>
                  </div>
                  <div>
                    <dt>Phone</dt>
                    <dd>{client.phone}</dd>
                  </div>
                  <div>
                    <dt>Projects</dt>
                    <dd>{projects}</dd>
                  </div>
                  <div>
                    <dt>Outstanding</dt>
                    <dd>{formatMoney(outstanding)}</dd>
                  </div>
                </dl>
                <p className="note">Billed {formatMoney(billed)} in total.</p>
              </Link>
            ))}
          </div>
        </>
      )}
    </div>
  )
}
