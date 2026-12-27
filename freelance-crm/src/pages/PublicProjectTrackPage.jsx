import { useCallback, useEffect, useRef, useState } from "react"
import PublicProjectTrackingView from "../components/projects/PublicProjectTrackingView.jsx"
import {
  PUBLIC_TRACKING_UNAVAILABLE,
  PUBLIC_TRACKING_UNAVAILABLE_HELP,
  readPublicProjectTracking,
} from "../lib/publicProjectTrackingApi.js"
import { readTrackingRequest } from "../lib/trackingFragment.js"

const PAGE_TITLE = "Project tracking · Freelance CRM"

function currentRequest() {
  return readTrackingRequest({
    hash: window.location.hash,
    search: window.location.search,
  })
}

export default function PublicProjectTrackPage() {
  const [view, setView] = useState({ status: "loading", projection: null, message: "", retry: false })
  const requestId = useRef(0)
  const abortRef = useRef(null)
  const tokenRef = useRef("")
  const retryLock = useRef(false)

  const clearPublicData = useCallback(() => {
    tokenRef.current = ""
    setView({ status: "loading", projection: null, message: "", retry: false })
  }, [])

  const loadCurrent = useCallback(async ({ preserve = false } = {}) => {
    const current = ++requestId.current
    abortRef.current?.abort()
    const controller = new AbortController()
    abortRef.current = controller
    const parsed = currentRequest()
    await Promise.resolve()
    if (current !== requestId.current) return
    if (!preserve) {
      setView({ status: "loading", projection: null, message: "", retry: false })
    }
    if (!parsed.ok) {
      tokenRef.current = ""
      if (current !== requestId.current) return
      setView({
        status: "unavailable",
        projection: null,
        message: PUBLIC_TRACKING_UNAVAILABLE,
        retry: false,
      })
      return
    }
    tokenRef.current = parsed.token
    const result = await readPublicProjectTracking(parsed.token, { signal: controller.signal })
    if (current !== requestId.current || controller.signal.aborted) return
    if (result.kind === "aborted") return
    if (!result.ok) {
      tokenRef.current = parsed.token
      setView({
        status: result.kind,
        projection: null,
        message: result.message,
        retry: Boolean(result.retry),
      })
      return
    }
    setView({
      status: "ready",
      projection: result.projection,
      message: "",
      retry: false,
    })
  }, [])

  useEffect(() => {
    const previousTitle = document.title
    document.title = PAGE_TITLE
    let robots = document.querySelector('meta[name="robots"]')
    const createdRobots = !robots
    if (!robots) {
      robots = document.createElement("meta")
      robots.setAttribute("name", "robots")
      document.head.appendChild(robots)
    }
    const previousRobots = robots.getAttribute("content")
    robots.setAttribute("content", "noindex, nofollow")

    Promise.resolve().then(() => {
      loadCurrent({ preserve: true })
    })

    function onHashChange() {
      clearPublicData()
      loadCurrent({ preserve: true })
    }
    function onPageShow(event) {
      if (event.persisted) {
        clearPublicData()
        loadCurrent({ preserve: true })
      }
    }
    function onVisible() {
      if (document.visibilityState === "hidden") return
      loadCurrent({ preserve: true })
    }

    window.addEventListener("hashchange", onHashChange)
    window.addEventListener("popstate", onHashChange)
    window.addEventListener("pageshow", onPageShow)
    window.addEventListener("focus", onVisible)
    document.addEventListener("visibilitychange", onVisible)

    return () => {
      requestId.current += 1
      abortRef.current?.abort()
      tokenRef.current = ""
      window.removeEventListener("hashchange", onHashChange)
      window.removeEventListener("popstate", onHashChange)
      window.removeEventListener("pageshow", onPageShow)
      window.removeEventListener("focus", onVisible)
      document.removeEventListener("visibilitychange", onVisible)
      document.title = previousTitle
      if (createdRobots) robots.remove()
      else if (previousRobots == null) robots.removeAttribute("content")
      else robots.setAttribute("content", previousRobots)
    }
  }, [clearPublicData, loadCurrent])

  async function retry() {
    if (retryLock.current) return
    retryLock.current = true
    try {
      await loadCurrent()
    } finally {
      retryLock.current = false
    }
  }

  return (
    <div className="public-track-page">
      <header className="public-track-brand">
        <p className="public-track-kicker">Freelance CRM</p>
        <h1>Project tracking</h1>
      </header>
      <main className="public-track-main">
        {view.status === "loading" ? (
          <p role="status">Loading public project information…</p>
        ) : null}
        {view.status === "ready" && view.projection ? (
          <div className="stack">
            <PublicProjectTrackingView projection={view.projection} titleAs="h2" />
            <p className="stat-hint">
              This page shows approved public information only. Refresh to check for an updated tracking status.
            </p>
            <button type="button" className="btn btn-secondary" onClick={retry}>
              Refresh
            </button>
          </div>
        ) : null}
        {view.status !== "loading" && view.status !== "ready" ? (
          <div className="stack" role="alert">
            <p>{view.message || PUBLIC_TRACKING_UNAVAILABLE}</p>
            {view.status === "unavailable" ? <p className="stat-hint">{PUBLIC_TRACKING_UNAVAILABLE_HELP}</p> : null}
            {view.retry ? (
              <button type="button" className="btn btn-primary" onClick={retry}>
                Retry
              </button>
            ) : null}
          </div>
        ) : null}
      </main>
    </div>
  )
}
