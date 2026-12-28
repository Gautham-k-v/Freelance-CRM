import { createContext, useCallback, useContext, useMemo, useRef, useState } from "react"
import { safeToastText } from "../lib/toastText.js"

const ToastContext = createContext(null)
const MAX_TOASTS = 4
const DEDUPE_MS = 4000
const AUTO_DISMISS = {
  success: 4000,
  info: 4500,
  warning: 6000,
  error: 7000,
}

const fallback = {
  push() {},
  success() {},
  error() {},
  warning() {},
  info() {},
  dismiss() {},
}

export function ToastProvider({ children }) {
  const [toasts, setToasts] = useState([])
  const recent = useRef(new Map())
  const timers = useRef(new Map())

  const dismiss = useCallback((id) => {
    const timer = timers.current.get(id)
    if (timer) {
      clearTimeout(timer)
      timers.current.delete(id)
    }
    setToasts((current) => current.filter((toast) => toast.id !== id))
  }, [])

  const push = useCallback((input) => {
    const tone = ["success", "error", "warning", "info"].includes(input?.tone) ? input.tone : "info"
    const message = safeToastText(input?.message, tone === "error" ? "The operation could not be completed." : "Done.")
    const title = input?.title ? safeToastText(input.title, "") : ""
    const key = `${tone}:${title}:${message}`
    const now = Date.now()
    const previous = recent.current.get(key)
    if (previous && now - previous < DEDUPE_MS) return
    recent.current.set(key, now)

    const id = `${now}-${Math.random().toString(16).slice(2)}`
    setToasts((current) => [...current, { id, tone, title, message }].slice(-MAX_TOASTS))
    const timeout = AUTO_DISMISS[tone]
    if (timeout) {
      timers.current.set(id, setTimeout(() => dismiss(id), timeout))
    }
  }, [dismiss])

  const value = useMemo(() => ({
    push,
    dismiss,
    success: (message, title) => push({ tone: "success", message, title }),
    error: (message, title) => push({ tone: "error", message, title }),
    warning: (message, title) => push({ tone: "warning", message, title }),
    info: (message, title) => push({ tone: "info", message, title }),
  }), [dismiss, push])

  return (
    <ToastContext.Provider value={value}>
      {children}
      <ToastViewport toasts={toasts} onDismiss={dismiss} />
    </ToastContext.Provider>
  )
}

// eslint-disable-next-line react-refresh/only-export-components -- hook is the public API for this provider
export function useToast() {
  return useContext(ToastContext) || fallback
}

function ToastViewport({ toasts, onDismiss }) {
  return (
    <div className="toast-viewport" aria-live="polite" aria-relevant="additions">
      {toasts.map((toast) => (
        <article
          key={toast.id}
          className={`toast toast-${toast.tone}`}
          role={toast.tone === "error" ? "alert" : "status"}
        >
          <div>
            {toast.title ? <strong>{toast.title}</strong> : null}
            <p>{toast.message}</p>
          </div>
          <button type="button" className="btn btn-ghost btn-sm" onClick={() => onDismiss(toast.id)}>
            Dismiss
          </button>
        </article>
      ))}
    </div>
  )
}
