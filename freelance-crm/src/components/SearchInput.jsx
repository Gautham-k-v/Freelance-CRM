import { IconSearch, IconX } from "./icons.jsx"

export default function SearchInput({ id, label = "Search", value, onChange, placeholder }) {
  return (
    <div className="search">
      <label className="sr-only" htmlFor={id}>
        {label}
      </label>
      <IconSearch />
      <input
        id={id}
        type="search"
        value={value}
        placeholder={placeholder}
        autoComplete="off"
        onChange={(event) => onChange(event.target.value)}
      />
      {value ? (
        <button type="button" className="search-clear" aria-label="Clear search" onClick={() => onChange("")}>
          <IconX />
        </button>
      ) : null}
    </div>
  )
}
