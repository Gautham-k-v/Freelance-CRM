import Button from "./Button.jsx"

export default function PrimaryButton({ className = "", type = "button", loading = false, children, ...props }) {
  return (
    <Button variant="primary" type={type} loading={loading} className={className} {...props}>
      {children}
    </Button>
  )
}
