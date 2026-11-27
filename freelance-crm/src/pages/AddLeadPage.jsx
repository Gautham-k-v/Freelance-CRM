import { useNavigate } from "react-router-dom"
import AddLeadForm from "../components/AddLeadForm.jsx"
import PageHeader from "../components/PageHeader.jsx"
import { usePageTitle } from "../hooks/usePageTitle.js"

export default function AddLeadPage() {
  const navigate = useNavigate()
  usePageTitle("Add lead")

  function close() {
    navigate("/leads", { replace: true })
  }

  return (
    <div className="stack form-page">
      <PageHeader title="Add lead" subtitle="Save a potential client and how you met them." />
      <div className="card card-pad">
        <AddLeadForm idPrefix="lead-page" onDone={close} onCancel={close} />
      </div>
    </div>
  )
}
