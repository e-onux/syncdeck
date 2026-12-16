import { spawnSync } from 'node:child_process'
import { mkdtempSync, rmSync } from 'node:fs'
import { tmpdir } from 'node:os'
import path from 'node:path'
import { afterEach, expect, it, vi } from 'vitest'
import { withSyncLock } from '../electron/lib/sync-lock.cjs'
import { runCli, createConfigStore, saveResult, runDueProfiles } from '../electron/scheduler-runner.cjs'

const dirs: string[] = []
function temporaryDirectory() {
  const dir = mkdtempSync(path.join(tmpdir(), 'syncdeck-lock-'))
  dirs.push(dir)
  return dir
}
afterEach(() => {
  for (const dir of dirs.splice(0)) rmSync(dir, { recursive: true, force: true })
})

it('blocks duplicate manual and scheduled starts while allowing another profile', async () => {
  const dir = temporaryDirectory()
  const store = createConfigStore(dir)
  store.update((config: {profiles: unknown[]}) => {
    config.profiles = [{ id: 'a', enabled: true, intervalMinutes: 5 }]
  })
  const argv = ['--user-data', dir, '--app-path', dir, '--resources-path', dir]
  const spawnImpl = vi.fn()
  await withSyncLock(dir, 'a', async () => {
    expect(await runCli(argv, { spawnImpl, accessSync: vi.fn() })).toBe(false)
    expect(spawnImpl).not.toHaveBeenCalled()
    await expect(withSyncLock(dir, 'a', vi.fn(), () => { throw Error('busy') })).rejects.toThrow('busy')
    expect(await withSyncLock(dir, 'b', () => true)).toBe(true)
  })
})

it('preserves both results and rechecks the schedule after acquiring a profile', async () => {
  const dir = temporaryDirectory()
  const store = createConfigStore(dir)
  const profiles = ['a', 'b'].map((id) => ({ id, intervalMinutes: 5, enabled: true }))
  const record = { ok: true, code: 0, finishedAt: new Date().toISOString() }
  store.update((config: {profiles: unknown[]}) => { config.profiles = profiles })
  const runProfile = vi.fn(async () => record)
  await runDueProfiles({
    ...store, runProfile,
    lock: (id: string, run: () => Promise<void>) => {
      if (id === 'a') store.update((config: unknown) => saveResult(config, profiles[0], record))
      return withSyncLock(dir, id, run)
    },
  })
  expect(runProfile).toHaveBeenCalledTimes(1)
  expect(runProfile).toHaveBeenCalledWith(profiles[1])
  expect((await store.readConfig()).lastRun).toEqual({ a: record, b: record })
})

it('excludes another process until a failed transfer releases the lock', async () => {
  const dir = temporaryDirectory()
  function contender() {
    const child = spawnSync(process.execPath, ['-e',
      "require('./electron/lib/sync-lock.cjs').withSyncLock(process.argv[1], 'a', () => true).then(console.log)", dir,
    ], { encoding: 'utf8' })
    expect(child.status, child.stderr).toBe(0)
    return child.stdout.trim()
  }
  await expect(withSyncLock(dir, 'a', async () => {
    expect(contender()).toBe('false')
    throw Error('transfer failed')
  })).rejects.toThrow('transfer failed')
  expect(contender()).toBe('true')
})
