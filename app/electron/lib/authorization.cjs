const { spawn } = require('node:child_process');

// All providers share the same loopback port. Keep ownership until close, even
// after cancellation, so a retry cannot race the previous listener.
function authorizationSession(start = spawn, timeoutMs = 5 * 60_000) {
  let active;
  function cancel(reason = 'AUTH_CANCELLED') {
    if (!active) return false;
    if (!active.reason) {
      const job = active;
      job.reason = reason;
      job.child.kill('SIGTERM');
      job.force = setTimeout(() => job.child.kill('SIGKILL'), 1500);
    }
    return true;
  }
  function run(binary, args, openBrowser) {
    return new Promise((resolve, reject) => {
      if (active) return reject(new Error('AUTH_BUSY'));
      const child = start(binary, args, { env: process.env, stdio: ['ignore', 'pipe', 'pipe'] });
      const job = { child };
      active = job;
      const timer = setTimeout(() => cancel('AUTH_TIMEOUT'), timeoutMs);
      let output = '';
      let diagnostic = '';
      child.stdout.on('data', (chunk) => { output += chunk; });
      child.stderr.on('data', (chunk) => {
        diagnostic += chunk;
        if (!openBrowser || job.url || job.reason) return;
        const url = diagnostic.match(/http:\/\/127\.0\.0\.1:53682\/auth\?state=[a-zA-Z0-9_-]+(?=\s)/)?.[0];
        if (!url) return;
        job.url = url;
        openBrowser(url).catch(() => {
          if (job === active) cancel('AUTH_FAILED');
        });
      });
      child.on('error', () => { job.reason ||= 'AUTH_FAILED'; });
      child.once('close', (code) => {
        clearTimeout(timer);
        clearTimeout(job.force);
        active = undefined;
        if (job.reason) return reject(new Error(job.reason));
        const text = output + '\n' + diagnostic;
        if (code !== 0) {
          const portBusy = /address already in use|only one usage of each socket address/i.test(text);
          return reject(new Error(portBusy ? 'AUTH_PORT_BUSY' : 'AUTH_FAILED'));
        }
        if (args[0] !== 'authorize') return resolve();
        const token = text.match(/--->\s*([\s\S]*?)\s*<---/)?.[1].trim();
        if (token) resolve(token);
        else reject(new Error('AUTH_FAILED'));
      });
    });
  }
  return { run, cancel, currentLink: () => active?.reason ? undefined : active?.url };
}

// The first drive offered by rclone can be a private metadata archive. Only
// use the primary drive after verifying its root by both Graph addresses.
async function primaryDrive(token, region = 'global', request = fetch) {
  const hosts = new Map([['global', 'graph.microsoft.com'], ['us', 'graph.microsoft.us'],
    ['de', 'graph.microsoft.de'], ['cn', 'microsoftgraph.chinacloudapi.cn']]);
  const host = hosts.get(region);
  const access = JSON.parse(token).access_token;
  if (!host || !access) throw new Error('AUTH_FAILED');
  const signal = AbortSignal.timeout(25000);
  async function get(path) {
    const response = await request('https://' + host + '/v1.0' + path, {
      headers: { Authorization: 'Bearer ' + access }, redirect: 'error', signal,
    });
    if (!response.ok) throw Object.assign(new Error('OneDrive HTTP ' + response.status), { status: response.status });
    return response.json();
  }
  const [drive, root] = await Promise.all([get('/me/drive'), get('/me/drive/root')]);
  const type = root.parentReference?.driveType || drive.driveType;
  if (!root.id || !['personal', 'business', 'documentLibrary'].includes(type)) throw new Error('ONEDRIVE_SETUP');
  const ids = new Set([root.parentReference?.driveId, drive.id]);
  if (type === 'personal' && /^[a-f0-9]{16}!/i.test(root.id)) ids.add(root.id.split('!')[0]);
  for (const id of ids) {
    if (!id || !/^[a-z0-9!_-]+$/i.test(id)) continue;
    try {
      if ((await get('/drives/' + id + '/root')).id === root.id) return { id, type };
    } catch (error) {
      if (![400, 404].includes(error.status)) throw error;
    }
  }
  throw new Error('ONEDRIVE_SETUP');
}

module.exports = { authorizationSession, primaryDrive };
