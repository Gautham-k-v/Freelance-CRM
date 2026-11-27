import { useCallback } from "react"
import { useNavigate } from "react-router-dom"
import AddLeadForm from "./AddLeadForm.jsx"
import Modal from "./Modal.jsx"

export default function AddLeadModal() {
  const navigate = useNavigate()
  const close = useCallback(() => {
    navigate("/leads", { replace: true })
  }, [navigate])

  return (
    <Modal title="Add lead" subtitle="Save a potential client and how you met them." onClose={close}>
      <AddLeadForm onDone={close} onCancel={close} />
    </Modal>
  )
}
