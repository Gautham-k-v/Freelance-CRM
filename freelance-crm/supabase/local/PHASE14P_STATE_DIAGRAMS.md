# Phase 14P state diagrams

## Meeting lifecycle

```mermaid
stateDiagram-v2
  [*] --> scheduled: schedule
  [*] --> waiting: start with waiting room
  [*] --> active: start without waiting room
  scheduled --> waiting: host opens waiting room
  scheduled --> active: host starts
  scheduled --> cancelled: cancel
  waiting --> active: first admission or host start
  waiting --> cancelled: cancel
  waiting --> completed: empty or host ends
  active --> completed: end for everyone
  active --> cancelled: cancel while active
  completed --> [*]
  cancelled --> [*]
```

## Direct-call lifecycle

```mermaid
stateDiagram-v2
  [*] --> ringing: authorized start
  ringing --> accepted: callee accepts
  ringing --> declined: callee declines
  ringing --> busy: callee busy
  ringing --> cancelled: caller cancels
  ringing --> missed: server timeout
  ringing --> failed: infrastructure failure
  accepted --> ended: hang up
  accepted --> failed: unrecoverable media failure
  declined --> [*]
  busy --> [*]
  cancelled --> [*]
  missed --> [*]
  ended --> [*]
  failed --> [*]
```

## Role-access matrix

| Operation | Admin | Developer | Client | Employer | Ineligible | Anonymous |
| --- | --- | --- | --- | --- | --- | --- |
| Project meeting | If project conversation access | Assigned/granted project | Own project | Own employer project | Deny | Deny |
| Direct call | Only if direct member | Only if direct member | Only if direct member | Only if direct member | Deny | Deny |
| Group meeting | Only if group member | Only if group member | Only if group member | Only if group member | Deny | Deny |
| Private meeting by role alone | Deny | Deny | Deny | Deny | Deny | Deny |
| Token issue | Same as meeting access plus admission | Same | Same | Same | Deny | Deny |
| Public tracking | No meeting access | No meeting access | No meeting access | No meeting access | No meeting access | No meeting access |

Administrators keep operational access to project conversations. That does not grant private direct or group meetings.
