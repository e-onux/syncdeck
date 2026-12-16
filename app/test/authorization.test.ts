import { EventEmitter } from 'node:events'
import { describe, expect, it, vi } from 'vitest'
import { authorizationSession, primaryDrive } from '../electron/lib/authorization.cjs'

function helper() {
  return Object.assign(new EventEmitter(), { stdout: new EventEmitter(), stderr: new EventEmitter(), kill: vi.fn() })
}

describe('OAuth helper lifetime', () => {
  it('prevents a second listener until cancellation actually frees the port', async () => {
    const first = helper()
    const second = helper()
    const start = vi.fn().mockReturnValueOnce(first).mockReturnValueOnce(second)
    const session = authorizationSession(start)
    const open = vi.fn(async () => {})
    const signIn = session.run('rclone', ['authorize'], open)
    first.stderr.emit('data', 'http://127.0.0.1:53682/auth?state=abc')
    expect(open).not.toHaveBeenCalled()
    first.stderr.emit('data', '123\n')
    expect(open).toHaveBeenCalledWith('http://127.0.0.1:53682/auth?state=abc123')
    session.cancel()
    expect(first.kill).toHaveBeenCalledWith('SIGTERM')
    await expect(session.run('rclone', ['authorize'])).rejects.toThrow('AUTH_BUSY')
    first.emit('close', null)
    await expect(signIn).rejects.toThrow('AUTH_CANCELLED')
    const retry = session.run('rclone', ['authorize'])
    second.stdout.emit('data', '----> test-token <----')
    second.emit('close', 0)
    await expect(retry).resolves.toBe('test-token')
    expect(session.currentLink()).toBeUndefined()
  })

  it('terminates an abandoned session and escalates only if still open', async () => {
    vi.useFakeTimers()
    try {
      const child = helper()
      const session = authorizationSession(() => child, 500)
      const pending = session.run('rclone', ['authorize'])
      vi.advanceTimersByTime(2000)
      expect(child.kill.mock.calls).toEqual([['SIGTERM'], ['SIGKILL']])
      child.emit('close', null)
      await expect(pending).rejects.toThrow('AUTH_TIMEOUT')
    } finally { vi.useRealTimers() }
  })

  it('keeps diagnostic output and authentication data out of port errors', async () => {
    const child = helper()
    const pending = authorizationSession(() => child).run('rclone', ['authorize'])
    child.stderr.emit('data', 'token=private bind: address already in use\nUsage: ...')
    child.emit('close', 1)
    await expect(pending).rejects.toThrow(/^AUTH_PORT_BUSY$/)
  })
})

describe('OneDrive setup', () => {
  const token = JSON.stringify({ access_token: 'test-only' })
  it('verifies the primary root before accepting a drive alias', async () => {
    const request = vi.fn(async (url: string) => {
      if (url.endsWith('/me/drive')) return Response.json({ id: 'real', driveType: 'personal' })
      if (url.endsWith('/me/drive/root')) return Response.json({ id: 'root', parentReference: { driveId: 'alias' } })
      return Response.json({ id: url.endsWith('/real/root') ? 'root' : 'wrong' })
    })
    await expect(primaryDrive(token, 'global', request)).resolves.toEqual({ id: 'real', type: 'personal' })
    expect(request).toHaveBeenCalledTimes(4)
  })
  it('rejects mismatched roots and unknown cloud regions', async () => {
    const request = vi.fn(async (url: string) => Response.json({
      id: url.includes('/drives/') ? 'wrong' : 'main', driveType: 'personal',
    }))
    await expect(primaryDrive(token, 'unknown', request)).rejects.toThrow()
    expect(request).not.toHaveBeenCalled()
    await expect(primaryDrive(token, 'global', request)).rejects.toThrow('ONEDRIVE_SETUP')
  })
})
