import { accountStatusLabel } from "./accountStatus.js"

export const TASK_STATUSES = [
  ["todo", "To Do"],
  ["in_progress", "In Progress"],
  ["review", "Review"],
  ["completed", "Completed"],
  ["blocked", "Blocked"],
]

export const TASK_PRIORITIES = [
  ["low", "Low"],
  ["medium", "Medium"],
  ["high", "High"],
  ["urgent", "Urgent"],
]

export function taskStatusLabel(value) {
  return TASK_STATUSES.find(([key]) => key === value)?.[1] || "To Do"
}

export function taskPriorityLabel(value) {
  return TASK_PRIORITIES.find(([key]) => key === value)?.[1] || "Medium"
}

export function emptyTaskForm() {
  return {
    title: "",
    description: "",
    projectId: "",
    assigneeUserId: "",
    status: "todo",
    priority: "medium",
    dueDate: "",
  }
}

export function formFromTask(task) {
  return {
    title: task?.title || "",
    description: task?.description || "",
    projectId: task?.project_id == null ? "" : String(task.project_id),
    assigneeUserId: task?.assignee_user_id || "",
    status: task?.status || "todo",
    priority: task?.priority || "medium",
    dueDate: task?.due_date ? String(task.due_date).slice(0, 10) : "",
  }
}

export function validateTaskForm(form, choices) {
  const errors = {}
  const title = form.title.trim()
  if (!title) errors.title = "Title is required."
  else if (title.length > 160) errors.title = "Title must be 160 characters or fewer."
  if (form.description.length > 2000) errors.description = "Description must be 2,000 characters or fewer."
  if (!form.projectId) errors.projectId = "Project is required."
  else if (!choices.projects.some((project) => String(project.id) === String(form.projectId))) {
    errors.projectId = "Choose a stored project."
  }
  if (!TASK_STATUSES.some(([value]) => value === form.status)) errors.status = "Choose a valid status."
  if (!TASK_PRIORITIES.some(([value]) => value === form.priority)) errors.priority = "Choose a valid priority."
  if (form.assigneeUserId && !choices.developers.some((developer) => developer.user_id === form.assigneeUserId)) {
    errors.assigneeUserId = "Choose a stored developer, or leave the task unassigned."
  }
  return errors
}

export function taskPayload(form) {
  return {
    title: form.title.trim(),
    description: form.description.trim() || null,
    project_id: Number(form.projectId),
    assignee_user_id: form.assigneeUserId || null,
    status: form.status,
    priority: form.priority,
    due_date: form.dueDate || null,
  }
}

export function developerLabel(developer) {
  const name = developer.profile?.full_name || developer.profile?.email || "Unnamed developer"
  const status = developer.profile?.status
  if (!status || status === "active") return name
  return `${name} · ${accountStatusLabel(status)}`
}
