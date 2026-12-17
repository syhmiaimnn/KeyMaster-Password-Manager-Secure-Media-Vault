'use strict';

// The checks every store must pass. store_memory.test.js runs them on the
// memory store, and store_mongo.test.js runs the very same checks on a real
// MongoDB, so the two stores are known to behave alike.

const { describe, it, beforeEach, afterEach } = require('node:test');
const assert = require('node:assert/strict');

const A = 'a'.repeat(32);
const B = 'b'.repeat(32);
const SEALED = 'QUJDREVGR0hJSktMTU5PUFFSU1RVVldYWVowMTIzNDU2Nzg5'; // any base64 text

function describeStoreContract(name, makeStore) {
  describe(`store contract: ${name}`, () => {
    let store;

    beforeEach(async () => {
      store = await makeStore();
      await store.ready();
    });

    afterEach(async () => {
      await store.close();
    });

    async function account(id) {
      return store.createAccount({ accountId: id, salt: 'c2FsdA==', hash: 'aGFzaA==' });
    }

    it('creates an account once and reads it back', async () => {
      assert.equal(await account(A), true);
      assert.equal(await account(A), false);
      const row = await store.getAccount(A);
      assert.equal(row.accountId, A);
      assert.equal(row.salt, 'c2FsdA==');
      assert.equal(row.hash, 'aGFzaA==');
      assert.equal(await store.getAccount(B), null);
    });

    it('saves items with rising change numbers', async () => {
      await account(A);
      const one = await store.putItem(A, 'item1', { version: 5, deleted: false, ciphertext: SEALED });
      const two = await store.putItem(A, 'item2', { version: 7, deleted: false, ciphertext: SEALED });
      assert.equal(one.ok, true);
      assert.equal(two.ok, true);
      assert.ok(two.seq > one.seq);
      assert.equal(await store.countItems(A), 2);
    });

    it('accepts only a higher version (last write wins)', async () => {
      await account(A);
      await store.putItem(A, 'item1', { version: 10, deleted: false, ciphertext: SEALED });

      const same = await store.putItem(A, 'item1', { version: 10, deleted: false, ciphertext: SEALED });
      assert.equal(same.ok, false);
      assert.equal(same.current.version, 10);

      const older = await store.putItem(A, 'item1', { version: 9, deleted: false, ciphertext: SEALED });
      assert.equal(older.ok, false);
      assert.equal(older.current.id, 'item1');

      const newer = await store.putItem(A, 'item1', { version: 11, deleted: false, ciphertext: SEALED });
      assert.equal(newer.ok, true);
      const row = await store.getItem(A, 'item1');
      assert.equal(row.version, 11);
      assert.equal(await store.countItems(A), 1);
    });

    it('lists only what changed after a change number, oldest first', async () => {
      await account(A);
      await store.putItem(A, 'i1', { version: 1, deleted: false, ciphertext: SEALED });
      const second = await store.putItem(A, 'i2', { version: 1, deleted: false, ciphertext: SEALED });
      await store.putItem(A, 'i1', { version: 2, deleted: false, ciphertext: SEALED });

      const all = await store.listItems(A, 0, 100);
      assert.deepEqual(all.items.map((x) => x.id), ['i2', 'i1']);
      assert.equal(all.more, false);

      const later = await store.listItems(A, second.seq, 100);
      assert.deepEqual(later.items.map((x) => x.id), ['i1']);
      assert.equal(later.items[0].version, 2);

      const none = await store.listItems(A, all.latestSeq, 100);
      assert.equal(none.items.length, 0);
    });

    it('pages with a limit and says when there is more', async () => {
      await account(A);
      for (let n = 1; n <= 5; n += 1) {
        await store.putItem(A, `i${n}`, { version: 1, deleted: false, ciphertext: SEALED });
      }
      const first = await store.listItems(A, 0, 2);
      assert.equal(first.items.length, 2);
      assert.equal(first.more, true);
      const next = await store.listItems(A, first.items[1].seq, 2);
      assert.equal(next.items.length, 2);
      assert.equal(next.more, true);
      const last = await store.listItems(A, next.items[1].seq, 2);
      assert.equal(last.items.length, 1);
      assert.equal(last.more, false);

      // Exactly as many as the limit is not "more".
      const exact = await store.listItems(A, 0, 5);
      assert.equal(exact.items.length, 5);
      assert.equal(exact.more, false);
    });

    it('keeps a deleted item as an empty marker', async () => {
      await account(A);
      await store.putItem(A, 'gone', { version: 1, deleted: false, ciphertext: SEALED });
      const done = await store.putItem(A, 'gone', { version: 2, deleted: true, ciphertext: SEALED });
      assert.equal(done.ok, true);
      const row = await store.getItem(A, 'gone');
      assert.equal(row.deleted, true);
      assert.equal(row.ciphertext, '');
      assert.equal(row.version, 2);

      // A marker for an item the server never saw is allowed too.
      const unknown = await store.putItem(A, 'never', { version: 3, deleted: true, ciphertext: '' });
      assert.equal(unknown.ok, true);
    });

    it('keeps accounts apart', async () => {
      await account(A);
      await account(B);
      await store.putItem(A, 'secret', { version: 1, deleted: false, ciphertext: SEALED });
      assert.equal(await store.getItem(B, 'secret'), null);
      assert.equal((await store.listItems(B, 0, 100)).items.length, 0);
      assert.equal(await store.countItems(B), 0);
    });

    it('refuses writes for an account that does not exist', async () => {
      const result = await store.putItem(A, 'x', { version: 1, deleted: false, ciphertext: SEALED });
      assert.equal(result.ok, false);
      assert.equal(result.noAccount, true);
    });

    it('lists the log newest first and honours the limit', async () => {
      await account(A);
      await store.addAudit(A, 'one', 'a');
      await store.addAudit(A, 'two', 'b');
      await store.addAudit(A, 'three', 'c');
      const all = await store.listAudit(A, 10);
      assert.deepEqual(all.map((x) => x.event), ['three', 'two', 'one']);
      assert.equal(all[0].detail, 'c');
      const two = await store.listAudit(A, 2);
      assert.equal(two.length, 2);
    });

    it('deletes an account with its items and its log', async () => {
      await account(A);
      await store.putItem(A, 'i1', { version: 1, deleted: false, ciphertext: SEALED });
      await store.addAudit(A, 'login_ok', '');
      assert.equal(await store.deleteAccount(A), true);
      assert.equal(await store.getAccount(A), null);
      assert.equal(await store.countItems(A), 0);
      assert.equal((await store.listAudit(A, 10)).length, 0);
      assert.equal(await store.deleteAccount(A), false);
    });

    it('gives every concurrent write its own change number', async () => {
      await account(A);
      const writes = [];
      for (let n = 1; n <= 12; n += 1) {
        writes.push(
          store.putItem(A, `c${n}`, { version: 1, deleted: false, ciphertext: SEALED }),
        );
      }
      const results = await Promise.all(writes);
      assert.ok(results.every((r) => r.ok));
      const seqs = new Set(results.map((r) => r.seq));
      assert.equal(seqs.size, 12);
    });

    it('lets only one of two concurrent writes of the same version win', async () => {
      await account(A);
      const [x, y] = await Promise.all([
        store.putItem(A, 'race', { version: 4, deleted: false, ciphertext: SEALED }),
        store.putItem(A, 'race', { version: 4, deleted: false, ciphertext: SEALED }),
      ]);
      assert.equal([x.ok, y.ok].filter(Boolean).length, 1);
      assert.equal(await store.countItems(A), 1);
    });
  });
}

module.exports = { describeStoreContract };
