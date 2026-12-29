import { useEffect, useId, useMemo, useRef, useState } from "react"
import { useNavigate } from "react-router-dom"
import { searchCrm } from "../lib/searchApi.js"
import SearchInput from "./SearchInput.jsx"

export default function GlobalSearch({ role }) {
  const navigate = useNavigate()
  const listId = useId()
  const rootRef = useRef(null)
  const [query, setQuery] = useState("")
  const [open, setOpen] = useState(false)
  const [status, setStatus] = useState("idle")
  const [groups, setGroups] = useState([])
  const [message, setMessage] = useState("")
  const [active, setActive] = useState(0)

  const needle = query.trim()
  const showPanel = open && needle.length >= 2
  const flat = useMemo(() => groups.flatMap((group) => group.rows), [groups])

  useEffect(() => {
    if (needle.length < 2) return undefined
    let cancelled = false
    const timer = setTimeout(() => {
      searchCrm(needle, role).then((result) => {
        if (cancelled) return
        setStatus(result.status)
        setGroups(result.groups || [])
        setMessage(result.message || "")
        setActive(0)
        setOpen(true)
      })
    }, 250)
    return () => {
      cancelled = true
      clearTimeout(timer)
    }
  }, [needle, role])

  useEffect(() => {
    function onPointer(event) {
      if (!rootRef.current?.contains(event.target)) setOpen(false)
    }
    document.addEventListener("mousedown", onPointer)
    return () => document.removeEventListener("mousedown", onPointer)
  }, [])

  function go(row) {
    if (!row) return
    setOpen(false)
    setQuery("")
    setStatus("idle")
    setGroups([])
    navigate(row.href)
  }

  function onKeyDown(event) {
    if (!showPanel && (event.key === "ArrowDown" || event.key === "Enter")) {
      if (flat.length) setOpen(true)
      return
    }
    if (event.key === "Escape") {
      setOpen(false)
      return
    }
    if (event.key === "ArrowDown") {
      event.preventDefault()
      setActive((value) => Math.min(flat.length - 1, value + 1))
    }
    if (event.key === "ArrowUp") {
      event.preventDefault()
      setActive((value) => Math.max(0, value - 1))
    }
    if (event.key === "Enter") {
      event.preventDefault()
      go(flat[active])
    }
  }

  return (
    <div className="global-search" ref={rootRef} onKeyDown={onKeyDown}>
      <SearchInput
        id="header-search"
        label="Search CRM"
        value={query}
        onChange={(value) => {
          setQuery(value)
          setOpen(true)
          if (value.trim().length < 2) {
            setStatus("idle")
            setGroups([])
            setMessage("")
          } else {
            setStatus("loading")
          }
        }}
        placeholder="Search CRM"
      />
      {showPanel ? (
        <div className="global-search-panel" role="listbox" id={listId} aria-label="Search results">
          {status === "loading" ? <p className="stat-hint">Searching…</p> : null}
          {status === "error" ? <p className="form-banner">{message || "Search could not be completed."}</p> : null}
          {status === "ready" && flat.length === 0 ? <p className="stat-hint">No authorized matches.</p> : null}
          {status === "ready"
            ? groups.map((group) => (
                <div key={group.label} className="global-search-group">
                  <p className="stat-hint">{group.label}</p>
                  {group.rows.map((row) => {
                    const index = flat.findIndex((item) => item.id === row.id)
                    return (
                      <button
                        key={row.id}
                        type="button"
                        role="option"
                        aria-selected={index === active}
                        className={index === active ? "global-search-option is-active" : "global-search-option"}
                        onMouseEnter={() => setActive(index)}
                        onClick={() => go(row)}
                      >
                        <strong>{row.title}</strong>
                        <span>{row.detail}</span>
                      </button>
                    )
                  })}
                </div>
              ))
            : null}
        </div>
      ) : null}
    </div>
  )
}
