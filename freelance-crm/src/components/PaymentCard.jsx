import { Link } from "react-router-dom"
import { clientById, projectById } from "../data/mockData.js"
import { formatDate, formatMoney } from "../utils/format.js"
import StatusBadge from "./StatusBadge.jsx"

export default function PaymentCard({ payment }) {
  const client = clientById(payment.clientId)
  const project = projectById(payment.projectId)

  return (
    <article className="card record-card">
      <div className="card-top">
        <div>
          <h3>{formatMoney(payment.amount)}</h3>
          {client ? (
            <Link className="text-link" to={`/clients/${client.id}`}>
              {client.company}
            </Link>
          ) : (
            <p>Client</p>
          )}
        </div>
        <StatusBadge status={payment.status} />
      </div>
      <dl className="meta-grid">
        <div>
          <dt>Project</dt>
          <dd>{project?.name || "—"}</dd>
        </div>
        <div>
          <dt>Payment date</dt>
          <dd>{formatDate(payment.date)}</dd>
        </div>
        <div>
          <dt>Method</dt>
          <dd>{payment.method}</dd>
        </div>
      </dl>
    </article>
  )
}
