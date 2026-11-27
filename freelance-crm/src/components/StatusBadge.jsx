import { badgeClass } from "../utils/format.js"

export default function StatusBadge({ status }) {
  return <span className={badgeClass(status)}>{status}</span>
}
