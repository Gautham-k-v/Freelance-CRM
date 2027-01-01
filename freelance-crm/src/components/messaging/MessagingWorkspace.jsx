import { useEffect, useMemo, useRef, useState } from "react"
import { useAuth } from "../../context/AuthContext.jsx"
import { useToast } from "../../context/ToastContext.jsx"
import { copyText } from "../../lib/clipboard.js"
import {
  addGroupMembers,
  archiveGroupConversation,
  bindMessageAttachment,
  cancelMessageAttachment,
  createGroupConversation,
  createMessageNonce,
  deleteOwnMessage,
  downloadMessageAttachment,
  editOwnMessage,
  highlightSearch,
  leaveGroupConversation,
  listConversationParticipants,
  listConversationPresence,
  listConversationReceipts,
  listDirectCandidates,
  listMessageAttachments,
  loadInbox,
  loadMessages,
  markConversationRead,
  mergeMessages,
  recoverConversationMessages,
  openDirectConversation,
  removeGroupMember,
  searchMessaging,
  sendMessage,
  setConversationPreference,
  setGroupMemberRole,
  subscribeConversation,
  transferGroupOwnership,
  uploadMessageAttachment,
} from "../../lib/messagingApi.js"
import { refreshUnreadCounts } from "../../lib/portalData.js"
import { formatDateTime } from "../../utils/format.js"
import PrimaryButton from "../PrimaryButton.jsx"
import Skeleton from "../Skeleton.jsx"
import { initials } from "../../utils/format.js"
import { joinMeeting, startConversationMeeting, startDirectCall } from "../../lib/meetingApi.js"
import { requestMeetingStart } from "../../lib/meetingEvents.js"
import MeetingPanel from "../meetings/MeetingPanel.jsx"

const FILTERS = [
  ["all", "All"],
  ["project", "Projects"],
  ["direct", "Direct"],
  ["group", "Groups"],
  ["unread", "Unread"],
]

export default function MessagingWorkspace() {
  const { session } = useAuth()
  const toast = useToast()
  const userId = session?.user?.id
  const [inbox, setInbox] = useState([])
  const [filter, setFilter] = useState("all")
  const [query, setQuery] = useState("")
  const [results, setResults] = useState([])
  const [selectedId, setSelectedId] = useState("")
  const [messages, setMessages] = useState([])
  const [threadLoading, setThreadLoading] = useState(false)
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
  const [participants, setParticipants] = useState([])
  const [presence, setPresence] = useState({})
  const [hiddenPresence, setHiddenPresence] = useState({})
  const [receipts, setReceipts] = useState({})
  const [attachments, setAttachments] = useState([])
  const [pendingAttachment, setPendingAttachment] = useState(null)
  const [uploadProgress, setUploadProgress] = useState(0)
  const [editing, setEditing] = useState(null)
  const logRef = useRef(null)
  const liveRef = useRef(null)
  const typingTimer = useRef(null)
  const typingExpiry = useRef(null)
  const dialogRef = useRef(null)
  const previousFocusRef = useRef(null)
  const messagesRef = useRef([])
  useEffect(() => {
    messagesRef.current = messages
  }, [messages])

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
      setInbox([])
      setSelectedId("")
      setMessages([])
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

  const selectedConversationId = inbox.find((item) => item.conversation_id === selectedId)?.conversation_id || ""

  useEffect(() => {
    const conversation = inbox.find((item) => item.conversation_id === selectedId)
    if (!conversation) return undefined
    let active = true
    async function loadThread() {
      setThreadLoading(true)
      setMessages([])
      setAttachments([])
      setReceipts({})
      const result = await loadMessages(conversation.conversation_id)
      if (!active) return
      setThreadLoading(false)
      if (!result.ok) {
        setNotice(result.message)
        setMessages([])
        setInbox((current) => current.filter((item) => item.conversation_id !== conversation.conversation_id))
        return
      }
      setMessages(result.rows)
      setHasOlder(result.hasOlder)
      await markConversationRead(conversation.conversation_id)
      refreshUnreadCounts()
      const [people, files, hidden] = await Promise.all([
        listConversationParticipants(conversation.conversation_id),
        listMessageAttachments(conversation.conversation_id),
        listConversationPresence(conversation.conversation_id),
      ])
      if (!active) return
      setParticipants(people.rows || [])
      setAttachments(files.rows || [])
      setHiddenPresence(Object.fromEntries((hidden.rows || []).map((row) => [row.user_id, row.presence_hidden])))
      setPresence(Object.fromEntries((hidden.rows || []).filter((row) => row.online && !row.presence_hidden).map((row) => [row.user_id, true])))
      const own = result.rows.filter((item) => item.author_id === userId && !String(item.id).startsWith("pending-")).slice(-12)
      const receiptEntries = await Promise.all(own.map(async (item) => {
        const listed = await listConversationReceipts(conversation.conversation_id, item.id)
        return [item.id, listed.rows || []]
      }))
      if (active) setReceipts(Object.fromEntries(receiptEntries))
    }
    loadThread()
    const liveChannel = subscribeConversation(conversation, {
      userId,
      presenceHidden: conversation.presence_hidden,
      onStatus: setLive,
      onRecover: () => {
        setMessages((current) => {
          recoverConversationMessages(conversation.conversation_id, current.map((item) => item.id)).then((result) => {
            if (!active || !result.ok) return
            setMessages((latest) => mergeMessages(latest.filter((item) => String(item.id).startsWith("pending-") || item.state === "failed"), result.rows))
            setHasOlder(result.hasOlder)
          })
          return current
        })
        listMessageAttachments(conversation.conversation_id).then((files) => {
          if (active) setAttachments(files.rows || [])
        })
      },
      onRevoked: () => {
        if (!active) return
        setMessages([])
        setInbox((rows) => rows.filter((item) => item.conversation_id !== conversation.conversation_id))
        setSelectedId("")
        setNotice("This conversation is no longer available.")
      },
      onMessage: () => {
        loadMessages(conversation.conversation_id).then((result) => {
          if (!active || !result.ok) return
          setMessages((current) => mergeMessages(current.filter((item) => String(item.id).startsWith("pending-") || item.state === "failed"), result.rows))
          setHasOlder(result.hasOlder)
        })
        listMessageAttachments(conversation.conversation_id).then((files) => {
          if (active) setAttachments(files.rows || [])
        })
        refreshInbox()
      },
      onReceipt: () => {
        const own = messagesRef.current.filter((item) => item.author_id === userId && !String(item.id).startsWith("pending-")).slice(-12)
        if (own.length === 0) return
        Promise.all(own.map(async (item) => {
          const listed = await listConversationReceipts(conversation.conversation_id, item.id)
          return [item.id, listed.rows || []]
        })).then((entries) => {
          if (active) setReceipts(Object.fromEntries(entries))
        })
      },
      onTyping: (payload) => {
        if (!active) return
        setTyping(Boolean(payload?.payload?.active))
        clearTimeout(typingExpiry.current)
        typingExpiry.current = setTimeout(() => setTyping(false), 4000)
      },
      onPresence: (state) => {
        if (!active) return
        setPresence(state || {})
      },
    })
    liveRef.current = liveChannel
    return () => {
      active = false
      setTyping(false)
      liveChannel.stop()
      liveRef.current = null
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps -- inbox is read only to resolve the selected conversation
  }, [selectedId, selectedConversationId, userId])

  useEffect(() => {
    if (!composerOpen) {
      if (previousFocusRef.current && typeof previousFocusRef.current.focus === "function") {
        previousFocusRef.current.focus()
        previousFocusRef.current = null
      }
      return undefined
    }
    previousFocusRef.current = document.activeElement
    const node = dialogRef.current?.querySelector("button, input, textarea")
    node?.focus()
    function onKey(event) {
      if (event.key === "Escape") setComposerOpen("")
    }
    window.addEventListener("keydown", onKey)
    return () => window.removeEventListener("keydown", onKey)
  }, [composerOpen])

  async function loadOlder() {
    const oldest = messages.find((item) => !String(item.id).startsWith("pending-"))
    if (!oldest || !selected) return
    const previousHeight = logRef.current?.scrollHeight || 0
    const result = await loadMessages(selected.conversation_id, {
      createdAt: oldest.created_at,
      id: oldest.id,
    })
    if (!result.ok) return
    setMessages((current) => mergeMessages(result.rows, current))
    setHasOlder(result.hasOlder)
    requestAnimationFrame(() => {
      if (!logRef.current) return
      logRef.current.scrollTop += logRef.current.scrollHeight - previousHeight
    })
  }

  async function submit(event) {
    event.preventDefault()
    const body = draft.trim()
    if ((!body && !pendingAttachment) || !selected) return
    const nonce = createMessageNonce()
    const optimistic = {
      id: `pending-${nonce}`,
      body: body || pendingAttachment?.display_name || "Attachment",
      author_id: userId,
      created_at: new Date().toISOString(),
      source: selected.kind === "project" ? "project" : "conversation",
      state: "sending",
      reply_to_id: replyTo?.id || null,
    }
    setMessages((current) => [...current, optimistic])
    setDraft("")
    setReplyTo(null)
    liveRef.current?.sendTyping(userId, false)
    const attachmentToSend = pendingAttachment
    const result = await sendMessage({
      conversation: selected,
      body: body || attachmentToSend?.display_name || "Attachment",
      replyToId: replyTo?.id || null,
      nonce,
    })
    if (!result.ok) {
      setMessages((current) => current.map((item) => (
        item.id === optimistic.id ? { ...item, state: "failed", nonce, attachment: attachmentToSend || null } : item
      )))
      setNotice(result.message)
      return
    }
    if (attachmentToSend) {
      await bindMessageAttachment(
        attachmentToSend.id,
        selected.kind === "project" ? "project" : "conversation",
        result.message.id,
      )
      setPendingAttachment(null)
      const files = await listMessageAttachments(selected.conversation_id)
      setAttachments(files.rows || [])
    }
    setMessages((current) => current.map((item) => (
      item.id === optimistic.id ? { ...result.message, source: optimistic.source, state: "sent" } : item
    )))
    refreshInbox()
  }

  async function retry(item) {
    if (!selected) return
    const result = await sendMessage({
      conversation: selected,
      body: item.body,
      replyToId: item.reply_to_id,
      nonce: item.nonce,
    })
    if (!result.ok) {
      setNotice(result.message)
      return
    }
    if (item.attachment) {
      await bindMessageAttachment(
        item.attachment.id,
        selected.kind === "project" ? "project" : "conversation",
        result.message.id,
      )
      setPendingAttachment((current) => (current?.id === item.attachment.id ? null : current))
      const files = await listMessageAttachments(selected.conversation_id)
      setAttachments(files.rows || [])
    }
    setMessages((current) => current.map((row) => (
      row.id === item.id ? { ...result.message, source: item.source, state: "sent" } : row
    )))
    refreshInbox()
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

  async function onAttach(event) {
    const file = event.target.files?.[0]
    event.target.value = ""
    if (!file || !selected) return
    setUploadProgress(5)
    const result = await uploadMessageAttachment(selected.conversation_id, file, setUploadProgress)
    if (!result.ok) {
      setNotice(result.message)
      toast.error(result.message)
      setUploadProgress(0)
      return
    }
    setPendingAttachment(result.attachment)
    toast.success("Attachment ready to send.")
  }

  function quoted(item) {
    if (!item.reply_to_id) return null
    return messages.find((row) => row.id === item.reply_to_id)
  }

  function receiptLabel(item) {
    if (item.state === "failed") return "Failed"
    if (item.state === "sending") return "Sending"
    const rows = receipts[item.id] || []
    if (rows.length > 0) return `Read by ${rows.length}`
    return "Sent"
  }

  function authorName(item, mine) {
    if (item.message_kind === "system") return "System"
    if (mine) return "You"
    const person = participants.find((row) => row.user_id === item.author_id)
    return person?.full_name || person?.email || "Participant"
  }

  function dayLabel(value) {
    if (!value) return ""
    return new Date(value).toLocaleDateString(undefined, { weekday: "short", month: "short", day: "numeric" })
  }

  return (
    <section className="messaging-workspace" data-live={live}>
      <div className={showList ? "messaging-list is-open" : "messaging-list"}>
        <header className="messaging-toolbar">
          <h2>Conversations</h2>
          <div className="messaging-actions">
            <button type="button" className="btn btn-primary" onClick={async () => {
              setComposerOpen("direct")
              const result = await listDirectCandidates()
              setCandidates(result.rows || [])
            }}>New direct message</button>
            <button type="button" className="btn btn-secondary" onClick={async () => {
              setComposerOpen("group")
              const result = await listDirectCandidates()
              setCandidates(result.rows || [])
            }}>New group</button>
          </div>
          <form className="messaging-search" onSubmit={runSearch}>
            <label htmlFor="message-search">Search conversations and messages</label>
            <input id="message-search" value={query} onChange={(event) => setQuery(event.target.value)} maxLength={80} />
            <button type="submit" className="btn btn-secondary">Search</button>
          </form>
          <div className="messaging-filters" role="tablist" aria-label="Conversation filters">
            {FILTERS.map(([id, label]) => (
              <button key={id} type="button" role="tab" className={filter === id ? "is-active" : ""} aria-selected={filter === id} onClick={() => setFilter(id)}>
                {label}
              </button>
            ))}
          </div>
        </header>
        {status === "loading" ? <div className="messaging-status"><Skeleton label="Loading conversations" /><p>Loading conversations…</p></div> : null}
        {status === "error" ? <p className="form-banner" role="alert">{notice || "Conversations could not be loaded."}</p> : null}
        {status === "ready" && visible.length === 0 ? <p className="chat-empty">No conversations in this view.</p> : null}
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
                <span className="messaging-inbox-row">
                  <span className="avatar" aria-hidden="true">{initials(item.title)}</span>
                  <span className="messaging-inbox-copy">
                    <strong>{item.pinned ? "Pinned · " : ""}{item.title}</strong>
                    <span>{item.last_body || "No messages yet"}</span>
                    {item.last_at ? <time dateTime={item.last_at}>{formatDateTime(item.last_at)}</time> : null}
                  </span>
                  {item.unread_count > 0 ? <span className="nav-count">{item.unread_count}</span> : null}
                </span>
              </button>
            </li>
          ))}
        </ul>
        {results.length > 0 ? (
          <ul className="messaging-search-results">
            {results.map((item) => (
              <li key={`${item.conversation_id}-${item.message_id || "title"}`}>
                <button type="button" onClick={() => {
                  setSelectedId(item.conversation_id)
                  setShowList(false)
                }}>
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
              <button type="button" className="btn btn-secondary messaging-back" onClick={() => setShowList(true)}>Back</button>
              <div className="messaging-thread-title">
                <h2>{selected.title}</h2>
                <p>{live === "SUBSCRIBED" ? "Live" : "Reconnecting"}</p>
              </div>
              <div className="messaging-actions messaging-thread-tools">
                {selected.kind === "direct" ? (
                  <>
                    <button
                      type="button"
                      className="btn btn-secondary btn-sm"
                      onClick={async () => {
                        const result = await startDirectCall(selected.conversation_id, "audio")
                        if (!result.ok) toast.error(result.error)
                        else if (result.call?.status === "busy") toast.warning("The other participant is busy.")
                      }}
                    >
                      Voice call
                    </button>
                    <button
                      type="button"
                      className="btn btn-secondary btn-sm"
                      onClick={async () => {
                        const result = await startDirectCall(selected.conversation_id, "video")
                        if (!result.ok) toast.error(result.error)
                        else if (result.call?.status === "busy") toast.warning("The other participant is busy.")
                      }}
                    >
                      Video call
                    </button>
                  </>
                ) : (
                  <button
                    type="button"
                    className="btn btn-secondary btn-sm"
                    onClick={async () => {
                      const result = await startConversationMeeting(selected.conversation_id, "video", true)
                      if (!result.ok) {
                        toast.error(result.error)
                        return
                      }
                      const joined = await joinMeeting(result.meeting.id)
                      if (!joined.ok) {
                        toast.error(joined.error)
                        return
                      }
                      requestMeetingStart({
                        kind: "meeting",
                        meetingId: result.meeting.id,
                        conversationId: selected.conversation_id,
                        mediaMode: "video",
                        title: selected.title,
                        canEnd: true,
                      })
                    }}
                  >
                    Start meeting
                  </button>
                )}
                <details className="messaging-more">
                  <summary>Conversation information</summary>
                  <button type="button" className="btn btn-ghost btn-sm" onClick={() => setConversationPreference(selected.conversation_id, { archived: !selected.archived }).then(refreshInbox)}>
                    {selected.archived ? "Unarchive" : "Archive"}
                  </button>
                  <button type="button" className="btn btn-ghost btn-sm" onClick={() => setConversationPreference(selected.conversation_id, { muted: !selected.muted }).then(refreshInbox)}>
                    {selected.muted ? "Unmute" : "Mute"}
                  </button>
                  <button type="button" className="btn btn-ghost btn-sm" onClick={() => setConversationPreference(selected.conversation_id, { pinned: !selected.pinned }).then(refreshInbox)}>
                    {selected.pinned ? "Unpin" : "Pin"}
                  </button>
                  <button type="button" className="btn btn-ghost btn-sm" onClick={() => setConversationPreference(selected.conversation_id, { markedUnread: true }).then(refreshInbox)}>
                    Mark unread
                  </button>
                  <button type="button" className="btn btn-ghost btn-sm" onClick={() => markConversationRead(selected.conversation_id).then(refreshInbox)}>
                    Mark read
                  </button>
                  <button
                    type="button"
                    className="btn btn-ghost btn-sm"
                    onClick={async () => {
                      const nextHidden = !hiddenPresence[userId]
                      const result = await setConversationPreference(selected.conversation_id, { presenceHidden: nextHidden })
                      if (!result.ok) {
                        setNotice(result.message)
                        return
                      }
                      setHiddenPresence((current) => ({ ...current, [userId]: nextHidden }))
                      if (nextHidden) {
                        setPresence((current) => {
                          const copy = { ...current }
                          delete copy[userId]
                          return copy
                        })
                      }
                      refreshInbox()
                    }}
                  >
                    {hiddenPresence[userId] ? "Show presence" : "Hide presence"}
                  </button>
                </details>
              </div>
            </header>
            <MeetingPanel conversation={selected} userId={userId} />
            <div className="chat-log" ref={logRef} aria-live="polite">
              {hasOlder ? <button type="button" className="btn btn-secondary" onClick={loadOlder}>Load older messages</button> : null}
              {threadLoading ? <div className="messaging-status"><Skeleton label="Loading messages" /><p>Loading messages…</p></div> : null}
              {!threadLoading && messages.length === 0 ? <p className="chat-empty">No messages in this conversation yet.</p> : null}
              {messages.map((item, index) => {
                const mine = item.author_id === userId
                const reply = quoted(item)
                const files = attachments.filter((file) => file.project_message_id === item.id || file.conversation_message_id === item.id)
                const previous = messages[index - 1]
                const showDay = dayLabel(item.created_at) && dayLabel(item.created_at) !== dayLabel(previous?.created_at)
                const grouped = Boolean(
                  previous
                  && previous.author_id === item.author_id
                  && !showDay
                  && !item.reply_to_id
                  && !previous.deleted_at
                )
                return (
                  <div key={item.id} className="messaging-log-item">
                  {showDay ? <p className="messaging-day">{dayLabel(item.created_at)}</p> : null}
                  <article className={`${mine ? "bubble mine" : "bubble"}${grouped ? " is-grouped" : ""}`}>
                    <div>
                      <header>
                        <strong>{authorName(item, mine)}</strong>
                        <time dateTime={item.created_at}>{item.created_at ? formatDateTime(item.created_at) : ""}</time>
                      </header>
                      {reply ? <p className="messaging-quote">{reply.deleted_at ? "Quoted message deleted." : reply.body}</p> : null}
                      {item.deleted_at ? <p>This message was deleted.</p> : <p>{item.body}</p>}
                      {item.edited_at && !item.deleted_at ? <small>Edited</small> : null}
                      {mine && item.message_kind !== "system" ? <small>{receiptLabel(item)}</small> : null}
                      {files.map((file) => (
                        <button
                          key={file.id}
                          type="button"
                          className="btn btn-secondary btn-sm messaging-file"
                          onClick={async () => {
                            const result = await downloadMessageAttachment(file)
                            if (!result.ok) {
                              setNotice(result.message)
                              toast.error(result.message)
                            }
                          }}
                        >
                          Download {file.display_name}
                        </button>
                      ))}
                      <div className="messaging-actions">
                        {!item.deleted_at && item.message_kind !== "system" ? <button type="button" className="btn btn-ghost btn-sm" onClick={() => setReplyTo(item)}>Reply</button> : null}
                        {!item.deleted_at ? <button type="button" className="btn btn-ghost btn-sm" onClick={() => copyText(item.body)}>Copy</button> : null}
                        {mine && !item.deleted_at && item.message_kind !== "system" ? <button type="button" className="btn btn-ghost btn-sm" onClick={() => setEditing(item)}>Edit</button> : null}
                        {mine && !item.deleted_at && item.message_kind !== "system" ? <button type="button" className="btn btn-danger-outline btn-sm" onClick={async () => {
                          const result = await deleteOwnMessage(item.source || (selected.kind === "project" ? "project" : "conversation"), item.id)
                          if (!result.ok) setNotice(result.message)
                          else setMessages((current) => current.map((row) => row.id === item.id ? { ...row, body: "", deleted_at: new Date().toISOString() } : row))
                        }}>Delete</button> : null}
                        {item.state === "failed" ? <button type="button" className="btn btn-secondary btn-sm" onClick={() => retry(item)}>Retry</button> : null}
                      </div>
                    </div>
                  </article>
                  </div>
                )
              })}
              {typing ? <p role="status">Someone is typing</p> : null}
            </div>
            {replyTo ? <p className="messaging-reply-bar">Replying to a message. <button type="button" className="btn btn-ghost btn-sm" onClick={() => setReplyTo(null)}>Cancel reply</button></p> : null}
            {editing ? (
              <form className="messaging-edit" onSubmit={async (event) => {
                event.preventDefault()
                const next = String(new FormData(event.currentTarget).get("edit") || "")
                const result = await editOwnMessage(editing.source || (selected.kind === "project" ? "project" : "conversation"), editing.id, next)
                if (!result.ok) setNotice(result.message)
                else {
                  setMessages((current) => current.map((row) => row.id === editing.id ? { ...row, body: next, edited_at: new Date().toISOString() } : row))
                  setEditing(null)
                }
              }}>
                <label htmlFor="edit-message">Edit message</label>
                <textarea id="edit-message" name="edit" defaultValue={editing.body} maxLength={2000} />
                <PrimaryButton type="submit">Save edit</PrimaryButton>
                <button type="button" className="btn btn-secondary" onClick={() => setEditing(null)}>Cancel edit</button>
              </form>
            ) : null}
            {notice ? <p className="form-banner" role="alert">{notice}</p> : null}
            {pendingAttachment ? (
              <p>
                Ready to send {pendingAttachment.display_name}.
                <button type="button" className="btn btn-ghost btn-sm" onClick={() => {
                  cancelMessageAttachment(pendingAttachment.id, pendingAttachment.object_name)
                  setPendingAttachment(null)
                }}>Cancel attachment</button>
              </p>
            ) : null}
            {uploadProgress > 0 && uploadProgress < 100 ? <p role="status">Uploading attachment {uploadProgress}%</p> : null}
            <form className="chat-composer" onSubmit={submit}>
              <label className="sr-only" htmlFor="message-draft">Message</label>
              <textarea
                id="message-draft"
                value={draft}
                maxLength={2000}
                onChange={(event) => {
                  const next = event.target.value
                  setDraft(next)
                  clearTimeout(typingTimer.current)
                  typingTimer.current = setTimeout(() => {
                    liveRef.current?.sendTyping(userId, next.trim().length > 0)
                  }, 350)
                }}
              />
              <label className="btn btn-secondary messaging-attach">
                Attach file
                <input type="file" accept=".jpg,.jpeg,.png,.webp,.gif,.pdf" onChange={onAttach} />
              </label>
              <PrimaryButton type="submit" disabled={!draft.trim() && !pendingAttachment}>Send</PrimaryButton>
            </form>
            <aside className="messaging-people" aria-label="Conversation participants">
              <h3>Participants</h3>
              <ul>
                {participants.map((person) => (
                  <li key={person.user_id}>
                    <span className="messaging-person">
                      <span className="avatar" aria-hidden="true">{initials(person.full_name || person.email)}</span>
                      <span>
                        <span>{person.full_name || person.email}</span>
                        <small>
                          {person.member_role}
                          {hiddenPresence[person.user_id] ? " · Presence hidden" : presence[person.user_id] ? " · Online" : " · Offline"}
                        </small>
                      </span>
                      <span className={presence[person.user_id] && !hiddenPresence[person.user_id] ? "presence-dot is-online" : "presence-dot"} aria-hidden="true" />
                    </span>
                    {selected.kind === "group" && person.user_id !== userId && ["owner", "manager"].includes(participants.find((row) => row.user_id === userId)?.member_role) ? (
                      <span className="messaging-actions">
                        <button
                          type="button"
                          className="btn btn-danger-outline btn-sm"
                          onClick={async () => {
                            const result = await removeGroupMember(selected.conversation_id, person.user_id)
                            if (!result.ok) setNotice(result.message)
                            else refreshInbox()
                          }}
                        >
                          Remove
                        </button>
                        {participants.find((row) => row.user_id === userId)?.member_role === "owner" ? (
                          <>
                            <button
                              type="button"
                              className="btn btn-secondary btn-sm"
                              onClick={async () => {
                                const result = await transferGroupOwnership(selected.conversation_id, person.user_id)
                                if (!result.ok) setNotice(result.message)
                                else refreshInbox()
                              }}
                            >
                              Make owner
                            </button>
                            <button
                              type="button"
                              className="btn btn-secondary btn-sm"
                              onClick={async () => {
                                const result = await setGroupMemberRole(
                                  selected.conversation_id,
                                  person.user_id,
                                  person.member_role === "manager" ? "member" : "manager",
                                )
                                if (!result.ok) setNotice(result.message)
                                else refreshInbox()
                              }}
                            >
                              {person.member_role === "manager" ? "Make member" : "Make manager"}
                            </button>
                          </>
                        ) : null}
                      </span>
                    ) : null}
                  </li>
                ))}
              </ul>
              {selected.kind === "group" ? (
                <div className="messaging-actions">
                  {["owner", "manager"].includes(participants.find((row) => row.user_id === userId)?.member_role) ? (
                    <button type="button" className="btn btn-secondary" onClick={async () => {
                      setComposerOpen("add")
                      const result = await listDirectCandidates()
                      setCandidates(result.rows || [])
                    }}>Add members</button>
                  ) : null}
                  <button
                    type="button"
                    className="btn btn-secondary"
                    onClick={async () => {
                      const result = await leaveGroupConversation(selected.conversation_id)
                      if (!result.ok) setNotice(result.message)
                      else refreshInbox()
                    }}
                  >
                    Leave group
                  </button>
                  {participants.find((row) => row.user_id === userId)?.member_role === "owner" ? (
                    <button
                      type="button"
                      className="btn btn-danger-outline"
                      onClick={async () => {
                        const result = await archiveGroupConversation(selected.conversation_id)
                        if (!result.ok) setNotice(result.message)
                        else refreshInbox()
                      }}
                    >
                      Archive group
                    </button>
                  ) : null}
                </div>
              ) : null}
            </aside>
          </>
        ) : (
          <div className="messaging-empty-state">
            {notice ? <p className="form-banner" role="alert">{notice}</p> : null}
            <p className="chat-empty">Choose a conversation.</p>
          </div>
        )}
      </div>
      {composerOpen ? (
        <div className="messaging-dialog" role="dialog" aria-modal="true" aria-labelledby="messaging-dialog-title" ref={dialogRef}>
          <h2 id="messaging-dialog-title">{composerOpen === "direct" ? "New direct message" : composerOpen === "add" ? "Add members" : "New group"}</h2>
          <button type="button" className="btn btn-secondary" onClick={() => setComposerOpen("")}>Close</button>
          {composerOpen === "direct" ? (
            <ul>
              {candidates.map((person) => (
                <li key={person.user_id}>
                  <button type="button" className="btn btn-secondary" onClick={() => startDirect(person)}>{person.full_name || person.email}</button>
                </li>
              ))}
            </ul>
          ) : composerOpen === "add" ? (
            <form onSubmit={async (event) => {
              event.preventDefault()
              const members = new FormData(event.currentTarget).getAll("member").map(String)
              const result = await addGroupMembers(selected.conversation_id, members)
              if (!result.ok) setNotice(result.message)
              else {
                setComposerOpen("")
                refreshInbox()
              }
            }}>
              <fieldset>
                <legend>Authorized members</legend>
                {candidates.map((person) => (
                  <label key={person.user_id}>
                    <input type="checkbox" name="member" value={person.user_id} />
                    {person.full_name || person.email}
                  </label>
                ))}
              </fieldset>
              <PrimaryButton type="submit">Add selected members</PrimaryButton>
            </form>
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
