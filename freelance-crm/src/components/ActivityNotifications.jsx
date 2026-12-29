import { useEffect, useRef, useState } from "react"
import { Link } from "react-router-dom"
import LoadingState from "./LoadingState.jsx"
import { useAuth } from "../context/AuthContext.jsx"
import { notificationHref } from "../lib/notificationLinks.js"
import {
  ACTIVITY_LIMIT,
  fetchActivityNotifications,
  fetchActivityUnreadCount,
  markActivityRead,
  markAllActivityRead,
  subscribeActivityRefresh,
} from "../lib/notificationsApi.js"
import { projectName } from "../lib/projectFields.js"
import { supabase } from "../lib/supabase.js"
import { formatDateTime } from "../utils/format.js"
import EmptyState from "./EmptyState.jsx"
import ErrorState from "./ErrorState.jsx"
import FilterDropdown from "./FilterDropdown.jsx"
import { notificationCategory } from "../lib/notificationEmailTemplates.js"

export default function ActivityNotifications() {
  const { profile } = useAuth()
  const [items, setItems] = useState(null)
  const [unreadState, setUnreadState] = useState({ status: "loading", count: 0 })
  const [markingId, setMarkingId] = useState("")
  const [markingAll, setMarkingAll] = useState(false)
  const [notice, setNotice] = useState("")
  const [success, setSuccess] = useState("")
  const [readFilter, setReadFilter] = useState("all")
  const [categoryFilter, setCategoryFilter] = useState("all")
  const actionLock = useRef(false)

  useEffect(() => {
    let active = true
    async function load() {
      const [result, unread] = await Promise.all([
        fetchActivityNotifications(),
        fetchActivityUnreadCount(),
      ])
      if (!active) return
      setUnreadState(unread.status === "ready"
        ? { status: "ready", count: unread.count }
        : { status: "error", count: 0 })
      if (result.status !== "ready") {
        setItems({ status: "error", rows: [], truncated: false, namesError: false, message: result.message })
        return
      }
      const ids = [...new Set(result.rows.map((row) => row.project_id).filter((id) => id != null))]
      if (ids.length === 0 || !supabase) {
        setItems({ status: "ready", rows: result.rows, truncated: result.truncated, namesError: false, message: "" })
        return
      }
      const projects = await supabase.from("projects").select("id, name").in("id", ids)
      if (!active) return
      const byId = new Map((projects.data ?? []).map((project) => [String(project.id), project]))
      setItems({
        status: "ready",
        truncated: result.truncated,
        namesError: Boolean(projects.error),
        message: "",
        rows: result.rows.map((row) => ({
          ...row,
          project: row.project_id == null ? null : byId.get(String(row.project_id)) || null,
        })),
      })
    }
    load()
    const unsubscribe = subscribeActivityRefresh(() => {
      if (active) load()
    })
    return () => {
      active = false
      unsubscribe()
    }
  }, [])

  async function markOne(notificationId) {
    if (actionLock.current) return
    actionLock.current = true
    setMarkingId(notificationId)
    setNotice("")
    try {
      const result = await markActivityRead(notificationId)
      if (!result.ok) {
        setSuccess("")
        setNotice(result.message)
        return
      }
      setSuccess("This activity alert was marked read.")
    } finally {
      actionLock.current = false
      setMarkingId("")
    }
  }

  async function markAll() {
    if (actionLock.current || unreadState.status !== "ready" || unreadState.count < 1) return
    actionLock.current = true
    setMarkingAll(true)
    setNotice("")
    try {
      const result = await markAllActivityRead()
      if (!result.ok) {
        setSuccess("")
        setNotice(result.message)
        return
      }
      setSuccess("The activity alerts were marked read.")
    } finally {
      actionLock.current = false
      setMarkingAll(false)
    }
  }

  const visibleRows =
    items?.status === "ready"
      ? items.rows.filter((row) => {
          if (readFilter === "unread" && row.read_at) return false
          if (readFilter === "read" && !row.read_at) return false
          if (categoryFilter !== "all" && notificationCategory(row.event_type) !== categoryFilter) return false
          return true
        })
      : []
  const visibleUnread = items?.status === "ready" ? items.rows.filter((row) => !row.read_at).length : 0
  const canMarkAll = items?.status === "ready" && unreadState.status === "ready" && unreadState.count > 0 && !markingAll && !markingId

  return (
    <section className="notice-section" aria-labelledby="activity-heading">
      <div className="section-toolbar">
        <div>
          <h2 id="activity-heading">Activity</h2>
          <p className="limit-note">CRM alerts for this account. Project messages stay in the list above.</p>
        </div>
        <button type="button" className="btn btn-secondary" disabled={!canMarkAll} onClick={markAll}>
          {markingAll ? "Marking…" : "Mark all activity read"}
        </button>
      </div>
      <div className="toolbar">
        <FilterDropdown
          id="activity-read-filter"
          label="Read state"
          value={readFilter}
          onChange={setReadFilter}
          options={[
            { value: "all", label: "All activity" },
            { value: "unread", label: "Unread" },
            { value: "read", label: "Read" },
          ]}
        />
        <FilterDropdown
          id="activity-category-filter"
          label="Category"
          value={categoryFilter}
          onChange={setCategoryFilter}
          options={[
            { value: "all", label: "All categories" },
            { value: "activity", label: "Activity" },
            { value: "messages", label: "Messages" },
            { value: "meetings", label: "Meetings" },
            { value: "finance", label: "Finance" },
            { value: "reminders", label: "Reminders" },
            { value: "account", label: "Account" },
          ]}
        />
      </div>
      {notice ? <p className="form-banner">{notice}</p> : null}
      {unreadState.status === "error" ? (
        <p className="form-banner">The full unread activity count could not be loaded. Mark all stays unavailable until that count loads.</p>
      ) : null}
      {success && !markingAll && !markingId ? <p className="limit-note">{success}</p> : null}
      {items?.status === "ready" && unreadState.status === "ready" && unreadState.count > visibleUnread ? (
        <p className="limit-note">Mark all activity read includes unread alerts that are not in this list.</p>
      ) : null}
      {!items ? <LoadingState label="Checking activity alerts" /> : null}
      {items?.status === "error" ? (
        <div className="card card-pad">
          <ErrorState title="Activity alerts could not be loaded" text={items.message} />
        </div>
      ) : null}
      {items?.status === "ready" && items.namesError ? (
        <p className="form-banner">Project names could not be loaded. The alerts stay listed without those names.</p>
      ) : null}
      {items?.status === "ready" && items.truncated ? (
        <p className="limit-note">This list shows the latest {ACTIVITY_LIMIT} activity alerts.</p>
      ) : null}
      {items?.status === "ready" && items.rows.length === 0 ? (
        <div className="card card-pad">
          <EmptyState
            title="No activity alerts"
            text="Task, invoice, and payment alerts appear here. Nothing is stored in the project-message list."
          />
        </div>
      ) : null}
      {items?.status === "ready" && items.rows.length > 0 && visibleRows.length === 0 ? (
        <div className="card card-pad">
          <EmptyState title="No matching activity alerts" text="Change the filters to see other alerts for this account." />
        </div>
      ) : null}
      {items?.status === "ready" && visibleRows.length > 0 ? (
        <ul className="plain-list notice-list">
          {visibleRows.map((row) => {
            const href = notificationHref(row.link_path, profile?.role)
            const when = row.created_at ? formatDateTime(row.created_at) : ""
            const unread = !row.read_at
            return (
              <li key={row.id} className={unread ? "is-unread" : "is-read"}>
                {href ? <Link to={href}>{row.title}</Link> : <strong>{row.title}</strong>}
                {row.body ? <p>{row.body}</p> : null}
                <span>
                  {unread ? "Unread" : "Read"}
                  {row.project ? ` · ${projectName(row.project)}` : ""}
                  {when ? ` · ${when}` : ""}
                </span>
                {unread ? (
                  <button type="button" className="btn btn-secondary" disabled={Boolean(markingId) || markingAll} onClick={() => markOne(row.id)}>
                    {markingId === row.id ? "Marking…" : "Mark read"}
                  </button>
                ) : null}
              </li>
            )
          })}
        </ul>
      ) : null}
    </section>
  )
}
