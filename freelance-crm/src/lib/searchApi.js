import { fetchClients } from "./clientsApi.js"
import { fetchDevelopers } from "./developersApi.js"
import { fetchEmployers } from "./employersApi.js"
import { fetchClientInvoices, fetchInvoices } from "./invoicesApi.js"
import { fetchLeads } from "./leadsApi.js"
import { fetchAdminProjects } from "./projectsApi.js"
import { supabase } from "./supabase.js"
import { fetchMyTasks, fetchTasks } from "./tasksApi.js"
import { PROJECT_PORTAL_COLUMNS } from "./projectColumns.js"

const LIMIT = 5

export function sanitizeSearchQuery(value) {
  return String(value || "")
    .replace(/[%_,.()]/g, " ")
    .replace(/\s+/g, " ")
    .trim()
    .slice(0, 80)
}

function matches(query, ...parts) {
  const needle = query.toLowerCase()
  return parts.filter(Boolean).join(" ").toLowerCase().includes(needle)
}

function take(rows) {
  return rows.slice(0, LIMIT)
}

export async function searchCrm(rawQuery, role) {
  const query = sanitizeSearchQuery(rawQuery)
  if (!supabase) return { status: "error", groups: [], message: "Supabase is not connected." }
  if (query.length < 2) return { status: "ready", groups: [], message: "" }

  if (role === "admin") {
    const [leads, clients, developers, employers, projects, tasks, invoices] = await Promise.all([
      fetchLeads(),
      fetchClients(),
      fetchDevelopers(),
      fetchEmployers(),
      fetchAdminProjects(),
      fetchTasks(),
      fetchInvoices(),
    ])
    if ([leads, clients, developers, employers, tasks, invoices].some((result) => result.status !== "ready") || projects.status !== "ready") {
      return { status: "error", groups: [], message: "Search could not be completed." }
    }
    const groups = [
      {
        label: "Leads",
        rows: take(leads.rows.filter((row) => matches(query, row.name, row.company_name, row.email)).map((row) => ({
          id: `lead-${row.id}`,
          title: row.name || "Lead",
          detail: row.company_name || "Lead",
          href: "/leads",
        }))),
      },
      {
        label: "Clients",
        rows: take(clients.rows.filter((row) => matches(query, row.profile?.full_name, row.profile?.email, row.company_name)).map((row) => ({
          id: `client-${row.id}`,
          title: row.profile?.full_name || row.company_name || "Client",
          detail: row.company_name || "Client",
          href: `/clients/${row.id}`,
        }))),
      },
      {
        label: "Developers",
        rows: take(developers.rows.filter((row) => matches(query, row.profile?.full_name, row.profile?.email, row.designation)).map((row) => ({
          id: `developer-${row.id}`,
          title: row.profile?.full_name || "Developer",
          detail: row.designation || "Developer",
          href: `/developers/${row.id}`,
        }))),
      },
      {
        label: "Employers",
        rows: take(employers.rows.filter((row) => matches(query, row.profile?.full_name, row.profile?.email, row.company_name)).map((row) => ({
          id: `employer-${row.id}`,
          title: row.profile?.full_name || row.company_name || "Employer",
          detail: row.company_name || "Employer",
          href: `/employers/${row.id}`,
        }))),
      },
      {
        label: "Projects",
        rows: take(projects.rows.filter((row) => matches(query, row.name, row.status)).map((row) => ({
          id: `project-${row.id}`,
          title: row.name || `Project ${row.id}`,
          detail: row.status || "Project",
          href: `/projects/${row.id}`,
        }))),
      },
      {
        label: "Tasks",
        rows: take(tasks.rows.filter((row) => matches(query, row.title, row.project?.name, row.assignee?.full_name)).map((row) => ({
          id: `task-${row.id}`,
          title: row.title || "Task",
          detail: row.project?.name || row.status || "Task",
          href: "/tasks",
        }))),
      },
      {
        label: "Invoices",
        rows: take(invoices.rows.filter((row) => matches(query, row.invoice_number, row.status, row.client?.profile?.full_name)).map((row) => ({
          id: `invoice-${row.id}`,
          title: row.invoice_number || "Invoice",
          detail: row.status || "Invoice",
          href: `/invoices/${row.id}`,
        }))),
      },
    ].filter((group) => group.rows.length > 0)
    return { status: "ready", groups, message: "" }
  }

  const projects = await supabase.from("projects").select(PROJECT_PORTAL_COLUMNS).limit(200)
  if (projects.error) return { status: "error", groups: [], message: "Search could not be completed." }
  const projectHref = role === "client" ? "/portal/projects" : role === "employer" ? "/company/projects" : "/work"
  const groups = []
  const projectRows = take((projects.data ?? []).filter((row) => matches(query, row.name, row.status)).map((row) => ({
    id: `project-${row.id}`,
    title: row.name || `Project ${row.id}`,
    detail: row.status || "Project",
    href: role === "developer" ? "/work" : `${projectHref}/${row.id}`,
  })))
  if (projectRows.length) groups.push({ label: "Projects", rows: projectRows })

  if (role === "developer") {
    const tasks = await fetchMyTasks()
    if (tasks.status !== "ready") return { status: "error", groups: [], message: "Search could not be completed." }
    const taskRows = take(tasks.rows.filter((row) => matches(query, row.title, row.project?.name)).map((row) => ({
      id: `task-${row.id}`,
      title: row.title || "Task",
      detail: row.project?.name || row.status || "Task",
      href: "/work/tasks",
    })))
    if (taskRows.length) groups.push({ label: "Tasks", rows: taskRows })
  }

  if (role === "client") {
    const invoices = await fetchClientInvoices()
    if (invoices.status !== "ready") return { status: "error", groups: [], message: "Search could not be completed." }
    const invoiceRows = take((invoices.invoices || []).filter((row) => matches(query, row.invoice_number, row.status)).map((row) => ({
      id: `invoice-${row.id}`,
      title: row.invoice_number || "Invoice",
      detail: row.status || "Invoice",
      href: `/portal/invoices/${row.id}`,
    })))
    if (invoiceRows.length) groups.push({ label: "Invoices", rows: invoiceRows })
  }

  return { status: "ready", groups, message: "" }
}
