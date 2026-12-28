import { useCallback, useEffect, useId, useRef, useState } from "react"
import { createPortal } from "react-dom"

export default function ActionMenu({ label = "More actions", items = [] }) {
  const [open, setOpen] = useState(false)
  const [coords, setCoords] = useState({ top: 0, left: 0 })
  const triggerRef = useRef(null)
  const menuRef = useRef(null)
  const menuId = useId()
  const visible = items.filter(Boolean)
  const itemCount = visible.length

  const placeMenu = useCallback(() => {
    const trigger = triggerRef.current
    if (!trigger) return
    const rect = trigger.getBoundingClientRect()
    const width = 220
    const estimatedHeight = Math.max(48, itemCount * 40 + 8)
    const left = Math.min(window.innerWidth - width - 8, Math.max(8, rect.right - width))
    const below = rect.bottom + 4
    const top = below + estimatedHeight > window.innerHeight - 8
      ? Math.max(8, rect.top - estimatedHeight - 4)
      : below
    setCoords({ top, left })
  }, [itemCount])

  useEffect(() => {
    if (!open) return undefined
    placeMenu()

    function onPointerDown(event) {
      if (menuRef.current?.contains(event.target) || triggerRef.current?.contains(event.target)) return
      setOpen(false)
    }

    function onKeyDown(event) {
      const buttons = [...(menuRef.current?.querySelectorAll("button:not([disabled])") || [])]
      const index = buttons.indexOf(document.activeElement)
      if (event.key === "Escape") {
        event.preventDefault()
        setOpen(false)
        triggerRef.current?.focus()
        return
      }
      if (event.key === "ArrowDown") {
        event.preventDefault()
        buttons[(index + 1) % buttons.length]?.focus()
      }
      if (event.key === "ArrowUp") {
        event.preventDefault()
        buttons[(index - 1 + buttons.length) % buttons.length]?.focus()
      }
      if (event.key === "Home") {
        event.preventDefault()
        buttons[0]?.focus()
      }
      if (event.key === "End") {
        event.preventDefault()
        buttons[buttons.length - 1]?.focus()
      }
    }

    function onReposition() {
      placeMenu()
    }

    document.addEventListener("mousedown", onPointerDown)
    document.addEventListener("keydown", onKeyDown)
    window.addEventListener("resize", onReposition)
    window.addEventListener("scroll", onReposition, true)
    menuRef.current?.querySelector("button:not([disabled])")?.focus()

    return () => {
      document.removeEventListener("mousedown", onPointerDown)
      document.removeEventListener("keydown", onKeyDown)
      window.removeEventListener("resize", onReposition)
      window.removeEventListener("scroll", onReposition, true)
    }
  }, [open, placeMenu])

  if (visible.length === 0) return null

  return (
    <>
      <button
        ref={triggerRef}
        type="button"
        className="btn btn-secondary btn-sm"
        aria-haspopup="menu"
        aria-expanded={open}
        aria-controls={menuId}
        onClick={() => setOpen((current) => !current)}
      >
        {label}
      </button>
      {open
        ? createPortal(
            <div
              ref={menuRef}
              id={menuId}
              className="action-menu"
              role="menu"
              style={{ top: coords.top, left: coords.left }}
            >
              {visible.map((item) => (
                <button
                  key={item.id || item.label}
                  type="button"
                  role="menuitem"
                  className={item.tone === "danger" ? "action-menu-item is-danger" : "action-menu-item"}
                  disabled={item.disabled}
                  title={item.title}
                  onClick={() => {
                    setOpen(false)
                    item.onSelect?.()
                    triggerRef.current?.focus()
                  }}
                >
                  {item.label}
                </button>
              ))}
            </div>,
            document.body,
          )
        : null}
    </>
  )
}
