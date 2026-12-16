import { expect, it } from 'vitest'
import { markStopping, selectedActivity, updateProgress } from '../src/lib/progress'
import type { TransferEvent } from '../src/types'

const file: TransferEvent = { id: '1', name: 'file', status: 'active', direction: 'upload', pct: 10 }

it('keeps file notifications, progress and stop actions with the right job', () => {
  const a = { id: 'a', running: true, pct: 30, speed: '5 MiB/s', transferEvents: [file] }
  const b = { id: 'b', running: true, pct: 91, transferEvents: [file] }
  let jobs = updateProgress(new Map(), a)
  jobs = markStopping(updateProgress(jobs, b), 'a')
  jobs = updateProgress(jobs, { id: 'a', running: true, transferEvents: [{ ...file, status: 'done', pct: 100 }] })
  jobs = updateProgress(jobs, b)
  jobs = updateProgress(jobs, { id: 'a', running: true, transferEvents: [file] })
  expect(jobs.get('b')).toEqual(b)
  expect([...jobs.keys()]).toEqual(['a', 'b'])
  jobs = updateProgress(jobs, { id: 'b', running: false })
  expect(jobs.size).toBe(1)
  expect(jobs.get('a')).toMatchObject({
    pct: 30, speed: a.speed, stopping: true, transferEvents: [{ status: 'done', pct: 100 }],
  })
  jobs = updateProgress(jobs, { id: 'a', running: false })
  expect(updateProgress(jobs, { id: 'a', running: true }).get('a')).toEqual({
    id: 'a', running: true, transferEvents: [],
  })
})

it('bounds each job log', () => {
  const transferEvents = Array.from({ length: 205 }, (_, i) => ({ ...file, id: String(i) }))
  const jobs = updateProgress(new Map(), { id: 'a', running: true, transferEvents })
  expect(jobs.get('a')?.transferEvents).toEqual(transferEvents.slice(5))
})

it('never substitutes the first active job for an idle, new, pending or finished profile', () => {
  const pending = new Set(['copy', 'move', 'starting'])
  let jobs = updateProgress(new Map(), { id: 'copy', running: true, pct: 34 })
  jobs = updateProgress(jobs, { id: 'move', running: true, pct: 81 })
  const select = (id: string | null) => selectedActivity(jobs, pending, id)
  expect(select('move').progress?.pct).toBe(81)
  for (const id of ['idle', null, 'starting']) {
    expect(select(id)).toEqual({ progress: undefined, runningHere: false, pendingHere: id === 'starting' })
  }
  expect(select('copy').progress?.pct).toBe(34)
  jobs = updateProgress(jobs, { id: 'copy', running: false })
  expect(select('copy').progress).toBeUndefined()
  pending.delete('copy')
  expect(select('copy').runningHere).toBe(false)
  expect(select('move').progress?.pct).toBe(81)
})
