export default function PrimaryButton({ className = "", type = "button", children, ...props }) {
  return (
    <button type={type} className={`btn btn-primary ${className}`.trim()} {...props}>
      {children}
    </button>
  )
}
