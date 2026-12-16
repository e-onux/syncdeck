const { mkdirSync, readFileSync, writeFileSync, renameSync, rmSync } = require('node:fs');
const { createHash, randomUUID } = require('node:crypto');
const path = require('node:path');
const { DatabaseSync } = require('node:sqlite');

// The desktop and the login agent compete only for the same profile.
// The OS releases SQLite locks if the owner exits unexpectedly.
function openLock(userData, name) {
  const dir = path.join(userData, 'locks');
  mkdirSync(dir, { recursive: true });
  return new DatabaseSync(path.join(dir, name + '.sqlite'));
}

async function withSyncLock(userData, id, run, onBusy = () => false) {
  const key = createHash('sha256').update(String(id)).digest('hex');
  const db = openLock(userData, key);
  try {
    try {
      db.exec('PRAGMA busy_timeout = 0; BEGIN IMMEDIATE');
    } catch (error) {
      if (error.errcode === 5) return onBusy(); // SQLITE_BUSY
      throw error;
    }
    return await run();
  } finally {
    db.close();
  }
}

// Serialize just the short read/modify/rename step, never a network request.
// Readers always see a complete version of profiles.json.
function updateConfig(userData, defaults, change) {
  const db = openLock(userData, 'config');
  const file = path.join(userData, 'profiles.json');
  const temp = file + '.' + randomUUID() + '.tmp';
  try {
    db.exec('PRAGMA busy_timeout = 3000; BEGIN IMMEDIATE');
    const config = defaults();
    try {
      Object.assign(config, JSON.parse(readFileSync(file, 'utf8')));
    } catch (error) {
      if (error.code !== 'ENOENT') throw error;
    }
    if (change(config) === false) return;
    writeFileSync(temp, JSON.stringify(config, null, 2), { mode: 0o600 });
    renameSync(temp, file);
  } finally {
    db.close();
    rmSync(temp, { force: true });
  }
}

module.exports = { withSyncLock, updateConfig };
