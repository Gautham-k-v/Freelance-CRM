# Phase 14P-UI visual audit

Sanitized. Screenshots were captured with disposable fixtures and stored locally. They are not committed because conversation participant lists can include original account names.

## Baseline

- Branch: `feature/advanced-meeting-platform`
- HEAD: `6735370de9364dfff5d4766fb3d7396f0a739930`
- Phase 14P-N: not present on this branch
- Capture method: headed-equivalent Playwright Chromium with synthetic camera and microphone
- Viewports reviewed: 1440 and 375
- Original-data check after cleanup: 8 users, 0 meetings, 0 fixtures, 4 notifications, 4 outbox rows, 2 conversations, 2 project messages

## Surfaces inspected

| Surface | Evidence | Result |
| --- | --- | --- |
| Messaging workspace | `messaging-project-1440.png` | Confirmed layout and hierarchy problems |
| Project conversation composer | same | Composer detached from the message log |
| Direct conversation | `direct-conversation-1440.png` | Large empty thread, wrapped call actions |
| Incoming video call | `incoming-call-1440.png` | Dialog lacks caller identity |
| Outgoing call | `outgoing-call-1440.png` | Dialog was not visible in the captured frame; source still shows a generic Calling dialog |
| Active video call | `active-video-call-1440.png` | Raw video, native selects, no tiles |
| Group meeting | `group-meeting-host-1440.png` | Empty canvas, wrapping text controls |
| Meeting chat | `meeting-chat-1440.png` | Chat squeezes video; composer remains below |
| Waiting room | `waiting-room-1440.png` | Waiting status is not a dedicated interface |
| Scheduled meeting form | messaging screenshot | Always expanded native form |
| Mobile meeting | `meeting-mobile-375.png` | Overlay does not cover the workspace; controls wrap |
| Device settings | active call screenshot | Native selects in the control row |
| Screen sharing | source review; headed capture deferred to after-state | Presenter layout is a two-column canvas without a thumbnail strip |
| Call and meeting history | source and empty direct conversation | Plain status text, no direction or outcome styling |

## Confirmed problems

### Meeting workspace

- Local and remote video are raw elements without participant tiles, names, or camera-off placeholders.
- The media canvas is a short dark band with unused white space below the controls.
- Participant list is always visible and shows admission text instead of microphone, camera, or host state.
- Meeting overlay leaves the messaging workspace visible underneath on desktop and mobile.
- Connection status is duplicated in the header.
- Duration is shown, but participant count and a compact quality indicator are missing from the hierarchy.

### Controls

- Controls are text buttons with inconsistent wrapping.
- Device selection uses native `<select>` elements.
- Leave and End meeting sit at opposite ends of a large empty row.
- End meeting has no confirmation.
- Mobile controls wrap into multiple rows and compete with the chat composer.

### Calling

- Incoming call dialog has no caller name, avatar, or conversation context.
- Decline is visually weaker than Accept.
- Outgoing dialog title is only “Calling…”.
- There is no pre-join preview. Camera and microphone start when the meeting stage mounts after join or accept.

### Chat and messaging

- Meeting chat opening collapses the video to a narrow strip.
- Meeting chat has no loading state, conversation heading, or unread indicator.
- The main conversation composer is separated from the message log by a large empty region.
- The schedule form occupies the conversation before any messages.
- Thread actions wrap onto two rows.
- Message bubbles have no avatars in the captured empty state; action buttons remain visible under each message in source.

### Scheduling, waiting room, and history

- Schedule form uses native date fields and a full-width primary button.
- Waiting-room admission is a one-line notice rather than a dedicated waiting interface.
- History rows are unstyled lists.

### Accessibility and responsive behavior

- Meeting controls lack icon-button names beyond visible text.
- Native selects and wrapping buttons reduce scanability.
- Mobile meeting layout does not keep essential controls reachable above the page composer.
- Focus rings exist on CRM buttons; meeting overlay layering still competes with the underlying page.

## Security observations retained

- Incoming accept still requires an explicit click before camera or microphone access.
- Waiting-room join still does not open the media stage until admission.
- Meeting chat still uses the existing conversation APIs.
- No public meeting links are present.

## Next

Implement 14P-UI-B through 14P-UI-J against these confirmed problems without changing authorization or media-token contracts.
