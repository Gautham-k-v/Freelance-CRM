import { useEffect, useMemo, useRef, useState } from "react"
import { useAuth } from "../../context/AuthContext.jsx"
import { copyText } from "../../lib/clipboard.js"
import {
  broadcastTyping,
  createGroupConversation,
  createMessageNonce,
  deleteOwnMessage,
  editOwnMessage,
  highlightSearch,
  listDirectCandidates,
  loadInbox,
  loadMessages,
  markConversationRead,
  openDirectConversation,
  searchMessaging,
  sendMessage,
  setConversationPreference,
  subscribeConversation,
} from "../../lib/messagingApi.js"
import { refreshUnreadCounts } from "../../lib/portalData.js"
import { formatDateTime } from "../../utils/format.js"
import PrimaryButton from "../PrimaryButton.jsx"

const FILTERS = [
  ["all", "All"],
  ["project", "Projects"],
  ["direct", "Direct"],
  ["group", "Groups"],
  ["unread", "Unread"],
]

export default function MessagingWorkspace() {
  const { session } = useAuth()
  const userId = session?.user?.id
  const [inbox, setInbox] = useState([])
  const [filter, setFilter] = useState("all")
  const [query, setQuery] = useState("")
  const [results, setResults] = useState([])
  const [selectedId, setSelectedId] = useState("")
  const [messages, setMessages] = useState([])
  const [hasOlder, setHasOlder] = useState(false)
  const [draft, setDraft] = useState("")
  const [notice, setNotice] = useState("")
  const [status, setStatus] = useState("loading")
  const [live, setLive] = useState("connecting")
  const [showList, setShowList] = useState(true)
  const [replyTo, setReplyTo] = useState(null)
  const [candidates, setCandidates] = useState([])
  const [composerOpen, setComposerOpen] = useState("")
  const [typing, setTyping] = useState(false)
  const logRef = useRef(null)
  const pending = useRef(new Map())

  const selected = inbox.find((item) => item.conversation_id === selectedId) || null
  const visible = useMemo(() => {
    return inbox.filter((item) => {
      if (filter === "unread") return item.unread_count > 0 && !item.archived
      if (filter === "all") return !item.archived
      return item.kind === filter && !item.archived
    })
  }, [filter, inbox])

  async function refreshInbox() {
    const result = await loadInbox()
    if (!result.ok) {
      setStatus("error")
      setNotice(result.message)
      return
    }
    setInbox(result.rows)
    setStatus("ready")
    setSelectedId((current) => current || result.rows[0]?.conversation_id || "")
  }

  useEffect(() => {
    let active = true
    loadInbox().then((result) => {
      if (!active) return
      if (!result.ok) {
        setStatus("error")
        setNotice(result.message)
        return
      }
      setInbox(result.rows)
      setStatus("ready")
      setSelectedId((current) => current || result.rows[0]?.conversation_id || "")
    })
    return () => {
      active = false
    }
  }, [])

  useEffect(() => {
    if (!selected) return undefined
    let active = true
    loadMessages(selected.conversation_id).then(async (result) => {
      if (!active) return
      if (!result.ok) {
        setNotice(result.message)
        setMessages([])
        return
      }
      setMessages(result.rows)
      setHasOlder(result.hasOlder)
      await markConversationRead(selected.conversation_id)
      refreshUnreadCounts()
    })
    const stop = subscribeConversation(selected, {
      onStatus: setLive,
      onMessage: () => {
        loadMessages(selected.conversation_id).then((result) => {
          if (!active || !result.ok) return
          setMessages(result.rows)
          setHasOlder(result.hasOlder)
        })
      },
      onTyping: (payload) => {
        if (!active || payload?.payload?.userId === userId) return
        setTyping(Boolean(payload?.payload?.active))
      },
    })
    return () => {
      active = false
      setTyping(false)
      stop()
    }
  }, [selected, userId])

  async function loadOlder() {
    const oldest = messages[0]
    if (!oldest || !selected) return
    const previousHeight = logRef.current?.scrollHeight || 0
    const result = await loadMessages(selected.conversation_id, {
      createdAt: oldest.created_at,
      id: oldest.id,
    })
    if (!result.ok) return
    setMessages((current) => [...result.rows, ...current])
    setHasOlder(result.hasOlder)
    requestAnimationFrame(() => {
      if (!logRef.current) return
      logRef.current.scrollTop += logRef.current.scrollHeight - previousHeight
    })
  }

  async function submit(event) {
    event.preventDefault()
    const body = draft.trim()
    if (!body || !selected) return
    const nonce = createMessageNonce()
    const optimistic = {
      id: `pending-${nonce}`,
      body,
      author_id: userId,
      created_at: new Date().toISOString(),
      source: selected.kind === "project" ? "project" : "conversation",
      state: "sending",
      reply_to_id: replyTo?.id || null,
    }
    pending.current.set(nonce, optimistic)
    setMessages((current) => [...current, optimistic])
    setDraft("")
    setReplyTo(null)
    broadcastTyping(selected.conversation_id, userId, false)
    const result = await sendMessage({
      conversation: selected,
      body,
      replyToId: replyTo?.id || null,
      nonce,
    })
    if (!result.ok) {
      setMessages((current) => current.map((item) => (
        item.id === optimistic.id ? { ...item, state: "failed", nonce } : item
      )))
      setNotice(result.message)
      return
    }
    setMessages((current) => current.map((item) => (
      item.id === optimistic.id ? { ...result.message, source: optimistic.source, state: "sent" } : item
    )))
    refreshInbox()
  }

  async function retry(item) {
    const result = await sendMessage({
      conversation: selected,
      body: item.body,
      replyToId: item.reply_to_id,
      nonce: item.nonce,
    })
    if (!result.ok) return
    setMessages((current) => current.map((row) => (
      row.id === item.id ? { ...result.message, source: item.source, state: "sent" } : row
    )))
  }

  async function runSearch(event) {
    event.preventDefault()
    if (query.trim().length < 2) {
      setResults([])
      return
    }
    const result = await searchMessaging(query.trim(), filter === "all" || filter === "unread" ? null : filter, filter === "unread")
    setResults(result.ok ? result.rows : [])
    if (!result.ok) setNotice(result.message)
  }

  async function startDirect(user) {
    const result = await openDirectConversation(user.user_id)
    if (!result.ok) {
      setNotice(result.message)
      return
    }
    setComposerOpen("")
    setSelectedId(result.conversationId)
    setShowList(false)
    refreshInbox()
  }

  async function startGroup(event) {
    event.preventDefault()
    const form = new FormData(event.currentTarget)
    const members = form.getAll("member").map(String)
    const result = await createGroupConversation(String(form.get("title") || ""), String(form.get("description") || ""), members)
    if (!result.ok) {
      setNotice(result.message)
      return
    }
    setComposerOpen("")
    setSelectedId(result.conversationId)
    refreshInbox()
  }

  return (
    <section className="messaging-workspace" data-live={live}>
      <div className={showList ? "messaging-list is-open" : "messaging-list"}>
        <header className="messaging-toolbar">
          <h1>Messages</h1>
          <div className="messaging-actions">
            <button type="button" onClick={async () => {
              setComposerOpen("direct")
              const result = await listDirectCandidates()
              setCandidates(result.rows || [])
            }}>New direct message</button>
            <button type="button" onClick={async () => {
              setComposerOpen("group")
              const result = await listDirectCandidates()
              setCandidates(result.rows || [])
            }}>New group</button>
          </div>
          <form onSubmit={runSearch}>
            <label htmlFor="message-search">Search conversations and messages</label>
            <input id="message-search" value={query} onChange={(event) => setQuery(event.target.value)} maxLength={80} />
            <button type="submit">Search</button>
          </form>
          <div className="messaging-filters" role="tablist" aria-label="Conversation filters">
            {FILTERS.map(([id, label]) => (
              <button key={id} type="button" role="tab" aria-selected={filter === id} onClick={() => setFilter(id)}>
                {label}
              </button>
            ))}
          </div>
        </header>
        {status === "loading" ? <p>Loading conversations…</p> : null}
        {status === "error" ? <p role="alert">{notice || "Conversations could not be loaded."}</p> : null}
        {status === "ready" && visible.length === 0 ? <p>No conversations in this view.</p> : null}
        <ul className="messaging-inbox">
          {visible.map((item) => (
            <li key={item.conversation_id}>
              <button
                type="button"
                className={item.conversation_id === selectedId ? "is-selected" : ""}
                onClick={() => {
                  setSelectedId(item.conversation_id)
                  setShowList(false)
                  setResults([])
                }}
              >
                <strong>{item.title}</strong>
                <span>{item.last_body || "No messages yet"}</span>
                {item.unread_count > 0 ? <span className="nav-count">{item.unread_count}</span> : null}
              </button>
            </li>
          ))}
        </ul>
        {results.length > 0 ? (
          <ul className="messaging-search-results">
            {results.map((item) => (
              <li key={`${item.conversation_id}-${item.message_id || "title"}`}>
                <button type="button" onClick={() => setSelectedId(item.conversation_id)}>
                  <strong>{item.title}</strong>
                  <span>{highlightSearch(item.snippet, query).map((part, index) => (
                    part.match ? <mark key={index}>{part.text}</mark> : <span key={index}>{part.text}</span>
                  ))}</span>
                </button>
              </li>
            ))}
          </ul>
        ) : null}
      </div>
      <div className={showList ? "messaging-thread" : "messaging-thread is-open"}>
        {selected ? (
          <>
            <header className="messaging-thread-head">
              <button type="button" className="messaging-back" onClick={() => setShowList(true)}>Back</button>
              <div>
                <h2>{selected.title}</h2>
                <p>{live === "SUBSCRIBED" ? "Live" : "Reconnecting"}</p>
              </div>
              <div className="messaging-actions">
                <button type="button" onClick={() => setConversationPreference(selected.conversation_id, { archived: !selected.archived }).then(refreshInbox)}>
                  {selected.archived ? "Unarchive" : "Archive"}
                </button>
                <button type="button" onClick={() => setConversationPreference(selected.conversation_id, { muted: !selected.muted }).then(refreshInbox)}>
                  {selected.muted ? "Unmute" : "Mute"}
                </button>
                <button type="button" onClick={() => setConversationPreference(selected.conversation_id, { pinned: !selected.pinned }).then(refreshInbox)}>
                  {selected.pinned ? "Unpin" : "Pin"}
                </button>
                <button type="button" onClick={() => setConversationPreference(selected.conversation_id, { markedUnread: true }).then(refreshInbox)}>
                  Mark unread
                </button>
              </div>
            </header>
            <div className="chat-log" ref={logRef} aria-live="polite">
              {hasOlder ? <button type="button" onClick={loadOlder}>Load older messages</button> : null}
              {messages.length === 0 ? <p className="chat-empty">No messages in this conversation yet.</p> : null}
              {messages.map((item) => {
                const mine = item.author_id === userId
                return (
                  <article key={item.id} className={mine ? "bubble mine" : "bubble"}>
                    <div>
                      <header>
                        <strong>{mine ? "You" : "Participant"}</strong>
                        <time dateTime={item.created_at}>{item.created_at ? formatDateTime(item.created_at) : ""}</time>
                      </header>
                      {item.deleted_at ? <p>This message was deleted.</p> : <p>{item.body}</p>}
                      {item.edited_at && !item.deleted_at ? <small>Edited</small> : null}
                      {mine ? <small>{item.state === "failed" ? "Failed" : item.state === "sending" ? "Sending" : "Sent"}</small> : null}
                      <div className="messaging-actions">
                        {!item.deleted_at ? <button type="button" onClick={() => setReplyTo(item)}>Reply</button> : null}
                        {!item.deleted_at ? <button type="button" onClick={() => copyText(item.body)}>Copy</button> : null}
                        {mine && !item.deleted_at ? <button type="button" onClick={async () => {
                          const next = window.prompt("Edit message", item.body)
                          if (!next) return
                          const result = await editOwnMessage(item.source || (selected.kind === "project" ? "project" : "conversation"), item.id, next)
                          if (!result.ok) setNotice(result.message)
                          else setMessages((current) => current.map((row) => row.id === item.id ? { ...row, body: next, edited_at: new Date().toISOString() } : row))
                        }}>Edit</button> : null}
                        {mine && !item.deleted_at ? <button type="button" onClick={async () => {
                          const result = await deleteOwnMessage(item.source || (selected.kind === "project" ? "project" : "conversation"), item.id)
                          if (!result.ok) setNotice(result.message)
                          else setMessages((current) => current.map((row) => row.id === item.id ? { ...row, body: "", deleted_at: new Date().toISOString() } : row))
                        }}>Delete</button> : null}
                        {item.state === "failed" ? <button type="button" onClick={() => retry(item)}>Retry</button> : null}
                      </div>
                    </div>
                  </article>
                )
              })}
              {typing ? <p role="status">Someone is typing</p> : null}
            </div>
            {replyTo ? <p>Replying to a message. <button type="button" onClick={() => setReplyTo(null)}>Cancel reply</button></p> : null}
            {notice ? <p className="form-banner" role="alert">{notice}</p> : null}
            <form className="chat-composer" onSubmit={submit}>
              <label className="sr-only" htmlFor="message-draft">Message</label>
              <textarea
                id="message-draft"
                value={draft}
                maxLength={2000}
                onChange={(event) => {
                  setDraft(event.target.value)
                  broadcastTyping(selected.conversation_id, userId, event.target.value.trim().length > 0)
                }}
              />
              <PrimaryButton type="submit" disabled={!draft.trim()}>Send</PrimaryButton>
            </form>
          </>
        ) : <p className="chat-empty">Choose a conversation.</p>}
      </div>
      {composerOpen ? (
        <div className="messaging-dialog" role="dialog" aria-modal="true" aria-labelledby="messaging-dialog-title">
          <h2 id="messaging-dialog-title">{composerOpen === "direct" ? "New direct message" : "New group"}</h2>
          <button type="button" onClick={() => setComposerOpen("")}>Close</button>
          {composerOpen === "direct" ? (
            <ul>
              {candidates.map((person) => (
                <li key={person.user_id}>
                  <button type="button" onClick={() => startDirect(person)}>{person.full_name || person.email}</button>
                </li>
              ))}
            </ul>
          ) : (
            <form onSubmit={startGroup}>
              <label htmlFor="group-title">Group name</label>
              <input id="group-title" name="title" required maxLength={80} />
              <label htmlFor="group-description">Description</label>
              <textarea id="group-description" name="description" maxLength={500} />
              <fieldset>
                <legend>Authorized members</legend>
                {candidates.map((person) => (
                  <label key={person.user_id}>
                    <input type="checkbox" name="member" value={person.user_id} />
                    {person.full_name || person.email}
                  </label>
                ))}
              </fieldset>
              <PrimaryButton type="submit">Create group</PrimaryButton>
            </form>
          )}
        </div>
      ) : null}
    </section>
  )
}
