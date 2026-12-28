export default function ErrorState({ title = "Something went wrong", text, action }) {
  return (
    <div className="error-state" role="alert">
      <h2>{title}</h2>
      {text ? <p>{text}</p> : null}
      {action}
    </div>
  )
}
