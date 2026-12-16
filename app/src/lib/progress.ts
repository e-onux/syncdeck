import type { SyncProgress, TransferEvent } from '../types'

export type Job = SyncProgress & { transferEvents: TransferEvent[]; stopping?: boolean }
export type Jobs = Map<string, Job>

// The editor and footer follow the selection, even when other jobs are active.
export function selectedActivity(jobs: Jobs, pending: ReadonlySet<string>, selectedId: string | null) {
  const progress = selectedId === null ? undefined : jobs.get(selectedId)
  return {
    progress,
    runningHere: Boolean(progress),
    pendingHere: selectedId !== null && pending.has(selectedId),
  }
}

export function updateProgress(jobs: Jobs, data: SyncProgress): Jobs {
  const next = new Map(jobs)
  if (!data.running) {
    next.delete(data.id)
    return next
  }

  // Stats and file notifications are independent, including for the same job.
  const previous = jobs.get(data.id)
  let lines = previous?.transferEvents ?? []
  if (data.transferEvents?.length) {
    const byId = new Map(lines.map((line) => [line.id, line]))
    for (const event of data.transferEvents) {
      const current = byId.get(event.id)
      if (!current || current.status === 'active' || event.status !== 'active') {
        byId.set(event.id, event)
      }
    }
    lines = [...byId.values()].slice(-200)
  }
  next.set(data.id, { ...previous, ...data, transferEvents: lines })
  return next
}

export function markStopping(jobs: Jobs, id: string): Jobs {
  const job = jobs.get(id)
  return job ? new Map(jobs).set(id, { ...job, stopping: true }) : jobs
}
