'use strict';

// A store that keeps everything in the memory of the running program.
//
// It has two jobs: the automatic tests use it (no database needed), and
// "npm run start:memory" uses it so the app can be tried before MongoDB Atlas
// is set up. Everything is lost when the server stops. The MongoDB store in
// store_mongo.js offers exactly the same methods, and test/contract.js runs
// the same checks against both.

function publicItem(row) {
  return {
    id: row.itemId,
    version: row.version,
    deleted: row.deleted,
    ciphertext: row.ciphertext,
    seq: row.seq,
  };
}

function createMemoryStore() {
  const accounts = new Map(); // accountId -> { salt, hash, seq, createdAt }
  const items = new Map(); // accountId -> Map(itemId -> row)
  const audit = new Map(); // accountId -> [ { at, event, detail } ]

  function rowsOf(accountId) {
    let rows = items.get(accountId);
    if (!rows) {
      rows = new Map();
      items.set(accountId, rows);
    }
    return rows;
  }

  return {
    kind: 'memory',

    async ready() {},
    async close() {},

    async createAccount({ accountId, salt, hash }) {
      if (accounts.has(accountId)) return false;
      accounts.set(accountId, { salt, hash, seq: 0, createdAt: new Date() });
      return true;
    },

    async getAccount(accountId) {
      const row = accounts.get(accountId);
      if (!row) return null;
      return { accountId, salt: row.salt, hash: row.hash, seq: row.seq };
    },

    async deleteAccount(accountId) {
      const existed = accounts.delete(accountId);
      items.delete(accountId);
      audit.delete(accountId);
      return existed;
    },

    // Items whose seq is greater than [since], oldest change first.
    async listItems(accountId, since, limit) {
      const account = accounts.get(accountId);
      const latestSeq = account ? account.seq : 0;
      const all = [...rowsOf(accountId).values()]
        .filter((row) => row.seq > since)
        .sort((a, b) => a.seq - b.seq);
      const page = all.slice(0, limit);
      return {
        items: page.map(publicItem),
        more: all.length > limit,
        latestSeq,
      };
    },

    async getItem(accountId, itemId) {
      const row = rowsOf(accountId).get(itemId);
      return row ? publicItem(row) : null;
    },

    async countItems(accountId) {
      return rowsOf(accountId).size;
    },

    // Last write wins by version: a write is accepted only when its version is
    // higher than the stored one.
    async putItem(accountId, itemId, { version, deleted, ciphertext }) {
      const account = accounts.get(accountId);
      if (!account) return { ok: false, noAccount: true };
      const rows = rowsOf(accountId);
      const existing = rows.get(itemId);
      if (existing && existing.version >= version) {
        return { ok: false, current: publicItem(existing) };
      }
      account.seq += 1;
      rows.set(itemId, {
        itemId,
        version,
        deleted,
        ciphertext: deleted ? '' : ciphertext,
        seq: account.seq,
        updatedAt: new Date(),
      });
      return { ok: true, seq: account.seq };
    },

    async addAudit(accountId, event, detail) {
      let list = audit.get(accountId);
      if (!list) {
        list = [];
        audit.set(accountId, list);
      }
      list.push({ at: new Date(), event, detail: detail || '' });
      if (list.length > 500) list.splice(0, list.length - 500);
    },

    // Newest first.
    async listAudit(accountId, limit) {
      const list = audit.get(accountId) || [];
      return list
        .slice(-limit)
        .reverse()
        .map((entry) => ({
          at: entry.at.toISOString(),
          event: entry.event,
          detail: entry.detail,
        }));
    },

    // Only for the tests: everything the "database" holds, as text.
    _dumpText() {
      return JSON.stringify({
        accounts: [...accounts.entries()],
        items: [...items.entries()].map(([id, rows]) => [id, [...rows.entries()]]),
        audit: [...audit.entries()],
      });
    },
  };
}

module.exports = { createMemoryStore };
