'use strict';

// Tests the web API from the outside, like the phone does, on a free port with
// the memory store. No database is needed.

const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const crypto = require('node:crypto');

const { createApp } = require('../src/app');
const { createMemoryStore } = require('../src/store_memory');
const { loadConfig } = require('../src/config');
const { signToken } = require('../src/auth');

const SECRET = 'x'.repeat(48);

function makeConfig(extra = {}) {
  return {
    ...loadConfig({}),
    jwtSecret: SECRET,
    lockAfterFailures: 3,
    lockSeconds: 60,
    loginLimit: 1000,
    registerLimit: 1000,
    apiLimit: 10000,
    ...extra,
  };
}

async function startServer(extra = {}) {
  const store = createMemoryStore();
  const config = makeConfig(extra);
  const app = createApp({ store, config });
  const server = await new Promise((resolve) => {
    const s = app.listen(0, '127.0.0.1', () => resolve(s));
  });
  const base = `http://127.0.0.1:${server.address().port}`;

  async function call(method, path, { body, token, raw } = {}) {
    const headers = {};
    if (body !== undefined || raw !== undefined) headers['content-type'] = 'application/json';
    if (token) headers.authorization = `Bearer ${token}`;
    const res = await fetch(base + path, {
      method,
      headers,
      body: raw !== undefined ? raw : body === undefined ? undefined : JSON.stringify(body),
    });
    let json = null;
    try {
      json = await res.json();
    } catch (_) {
      json = null;
    }
    return { status: res.status, json, headers: res.headers };
  }

  return {
    store,
    config,
    call,
    close: () => new Promise((resolve) => server.close(resolve)),
  };
}

function newAccount() {
  return {
    accountId: crypto.randomBytes(16).toString('hex'),
    authKey: crypto.randomBytes(32).toString('base64'),
  };
}

// Some base64 text that looks like a sealed item (nonce + text + tag).
function sealed(label = 'x') {
  return crypto
    .createHash('sha256')
    .update(label)
    .digest()
    .toString('base64')
    .replace(/=+$/, '')
    .padEnd(60, 'A');
}

async function registerAndLogin(srv) {
  const acct = newAccount();
  const reg = await srv.call('POST', '/v1/accounts', { body: acct });
  assert.equal(reg.status, 201);
  const login = await srv.call('POST', '/v1/session', { body: acct });
  assert.equal(login.status, 200);
  return { ...acct, token: login.json.token };
}

describe('API: open routes', () => {
  let srv;
  before(async () => {
    srv = await startServer();
  });
  after(async () => {
    await srv.close();
  });

  it('answers /health with the store kind and security headers', async () => {
    const res = await srv.call('GET', '/health');
    assert.equal(res.status, 200);
    assert.equal(res.json.ok, true);
    assert.equal(res.json.store, 'memory');
    assert.ok(res.headers.get('x-content-type-options'));
    assert.equal(res.headers.get('x-powered-by'), null);
  });

  it('creates an account once, then says it exists', async () => {
    const acct = newAccount();
    const first = await srv.call('POST', '/v1/accounts', { body: acct });
    assert.equal(first.status, 201);
    const second = await srv.call('POST', '/v1/accounts', { body: acct });
    assert.equal(second.status, 409);
    assert.equal(second.json.error, 'account_exists');
  });

  it('refuses a bad account id or login key', async () => {
    const good = newAccount();
    const cases = [
      { accountId: 'short', authKey: good.authKey },
      { accountId: 'G'.repeat(32), authKey: good.authKey },
      { accountId: good.accountId, authKey: 'not-base64!' },
      { accountId: good.accountId, authKey: Buffer.alloc(31).toString('base64') },
      { accountId: good.accountId },
      {},
    ];
    for (const body of cases) {
      const res = await srv.call('POST', '/v1/accounts', { body });
      assert.equal(res.status, 400, JSON.stringify(body));
    }
  });

  it('refuses a login key spelled in a non-standard way', async () => {
    const good = newAccount();
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
    // The last letter before the "=" carries 4 bits of data and 2 spare bits.
    // Changing only the spare bits decodes to the same 32 bytes, but it is not
    // the text a phone would send, so it must be refused.
    const at = good.authKey.length - 2;
    const index = alphabet.indexOf(good.authKey[at]);
    const twisted = alphabet[index ^ 1];
    const odd = good.authKey.slice(0, at) + twisted + '=';
    assert.deepEqual(Buffer.from(odd, 'base64'), Buffer.from(good.authKey, 'base64'));
    const res = await srv.call('POST', '/v1/accounts', {
      body: { accountId: good.accountId, authKey: odd },
    });
    assert.equal(res.status, 400);
  });

  it('logs in with the right key and refuses the wrong one the same way as an unknown account', async () => {
    const acct = newAccount();
    await srv.call('POST', '/v1/accounts', { body: acct });

    const ok = await srv.call('POST', '/v1/session', { body: acct });
    assert.equal(ok.status, 200);
    assert.ok(ok.json.token.split('.').length === 3);

    const wrong = await srv.call('POST', '/v1/session', {
      body: { accountId: acct.accountId, authKey: newAccount().authKey },
    });
    const unknown = await srv.call('POST', '/v1/session', { body: newAccount() });
    assert.equal(wrong.status, 401);
    assert.equal(unknown.status, 401);
    assert.deepEqual(wrong.json, unknown.json);
  });

  it('never stores the login key itself', async () => {
    const acct = newAccount();
    await srv.call('POST', '/v1/accounts', { body: acct });
    const text = srv.store._dumpText();
    assert.ok(!text.includes(acct.authKey), 'the login key must not be in storage');
    assert.ok(text.includes(acct.accountId));
  });

  it('answers unknown routes and broken JSON in plain JSON', async () => {
    const nope = await srv.call('GET', '/nothing');
    assert.equal(nope.status, 404);
    const broken = await srv.call('POST', '/v1/accounts', { raw: '{not json' });
    assert.equal(broken.status, 400);
    assert.equal(broken.json.error, 'bad_json');
    const big = await srv.call('POST', '/v1/accounts', { raw: JSON.stringify({ x: 'a'.repeat(200000) }) });
    assert.equal(big.status, 413);
  });
});

describe('API: locking and limits', () => {
  it('locks an account after repeated wrong keys, then lets the right key in after the lock', async () => {
    const srv = await startServer({ lockAfterFailures: 3, lockSeconds: 1 });
    try {
      const acct = newAccount();
      await srv.call('POST', '/v1/accounts', { body: acct });
      const wrong = { accountId: acct.accountId, authKey: newAccount().authKey };

      for (let n = 0; n < 3; n += 1) {
        const res = await srv.call('POST', '/v1/session', { body: wrong });
        assert.equal(res.status, 401);
      }
      const locked = await srv.call('POST', '/v1/session', { body: acct });
      assert.equal(locked.status, 429);
      assert.equal(locked.json.error, 'locked');

      await new Promise((resolve) => setTimeout(resolve, 1200));
      const again = await srv.call('POST', '/v1/session', { body: acct });
      assert.equal(again.status, 200);
    } finally {
      await srv.close();
    }
  });

  it('limits how many logins one address may try', async () => {
    const srv = await startServer({ loginLimit: 4 });
    try {
      let last = 0;
      for (let n = 0; n < 6; n += 1) {
        const res = await srv.call('POST', '/v1/session', { body: newAccount() });
        last = res.status;
      }
      assert.equal(last, 429);
    } finally {
      await srv.close();
    }
  });
});

describe('API: items', () => {
  let srv;
  let me;
  before(async () => {
    srv = await startServer();
    me = await registerAndLogin(srv);
  });
  after(async () => {
    await srv.close();
  });

  it('needs a login token for everything under /v1/items', async () => {
    assert.equal((await srv.call('GET', '/v1/items')).status, 401);
    assert.equal((await srv.call('GET', '/v1/items', { token: 'abc.def.ghi' })).status, 401);
    const expired = signToken(me.accountId, SECRET, -10);
    assert.equal((await srv.call('GET', '/v1/items', { token: expired })).status, 401);
    const otherSecret = signToken(me.accountId, 'y'.repeat(48), 600);
    assert.equal((await srv.call('GET', '/v1/items', { token: otherSecret })).status, 401);
  });

  it('saves, lists and updates an item with last-write-wins', async () => {
    const id = '1700000000000001';
    const put1 = await srv.call('PUT', `/v1/items/${id}`, {
      token: me.token,
      body: { version: 100, ciphertext: sealed('one') },
    });
    assert.equal(put1.status, 200);
    assert.equal(put1.json.ok, true);

    const list = await srv.call('GET', '/v1/items?since=0', { token: me.token });
    assert.equal(list.status, 200);
    assert.equal(list.json.items.length, 1);
    assert.equal(list.json.items[0].id, id);
    assert.equal(list.json.items[0].ciphertext, sealed('one'));

    const old = await srv.call('PUT', `/v1/items/${id}`, {
      token: me.token,
      body: { version: 100, ciphertext: sealed('two') },
    });
    assert.equal(old.status, 409);
    assert.equal(old.json.error, 'version_conflict');
    assert.equal(old.json.current.version, 100);
    assert.equal(old.json.current.ciphertext, sealed('one'));

    const newer = await srv.call('PUT', `/v1/items/${id}`, {
      token: me.token,
      body: { version: 101, ciphertext: sealed('two') },
    });
    assert.equal(newer.status, 200);
    assert.ok(newer.json.seq > put1.json.seq);
  });

  it('refuses bad items', async () => {
    const cases = [
      ['/v1/items/bad%20id', { version: 5, ciphertext: sealed() }],
      ['/v1/items/ok1', { version: 0, ciphertext: sealed() }],
      ['/v1/items/ok1', { version: 1.5, ciphertext: sealed() }],
      ['/v1/items/ok1', { version: 5, ciphertext: 'short' }],
      ['/v1/items/ok1', { version: 5, ciphertext: '*'.repeat(80) }],
      ['/v1/items/ok1', { version: 5 }],
      ['/v1/items/ok1', {}],
    ];
    for (const [path, body] of cases) {
      const res = await srv.call('PUT', path, { token: me.token, body });
      assert.equal(res.status, 400, `${path} ${JSON.stringify(body)}`);
    }
  });

  it('deletes with a marker and keeps older versions from coming back', async () => {
    const id = 'to-delete';
    await srv.call('PUT', `/v1/items/${id}`, { token: me.token, body: { version: 10, ciphertext: sealed('a') } });

    const stale = await srv.call('DELETE', `/v1/items/${id}?version=9`, { token: me.token });
    assert.equal(stale.status, 409);

    const gone = await srv.call('DELETE', `/v1/items/${id}?version=11`, { token: me.token });
    assert.equal(gone.status, 200);

    const list = await srv.call('GET', '/v1/items?since=0&limit=500', { token: me.token });
    const row = list.json.items.find((x) => x.id === id);
    assert.equal(row.deleted, true);
    assert.equal(row.ciphertext, '');

    const back = await srv.call('PUT', `/v1/items/${id}`, { token: me.token, body: { version: 10, ciphertext: sealed('a') } });
    assert.equal(back.status, 409);
    assert.equal(back.json.current.deleted, true);
  });

  it('refuses a delete without a valid version', async () => {
    const res = await srv.call('DELETE', '/v1/items/x1?version=abc', { token: me.token });
    assert.equal(res.status, 400);
    const none = await srv.call('DELETE', '/v1/items/x1', { token: me.token });
    assert.equal(none.status, 400);
  });

  it('pages through the list with since and limit', async () => {
    const other = await registerAndLogin(srv);
    for (let n = 1; n <= 5; n += 1) {
      const res = await srv.call('PUT', `/v1/items/p${n}`, {
        token: other.token,
        body: { version: n, ciphertext: sealed(`p${n}`) },
      });
      assert.equal(res.status, 200);
    }
    const first = await srv.call('GET', '/v1/items?since=0&limit=2', { token: other.token });
    assert.equal(first.json.items.length, 2);
    assert.equal(first.json.more, true);
    const second = await srv.call('GET', `/v1/items?since=${first.json.items[1].seq}&limit=10`, { token: other.token });
    assert.equal(second.json.items.length, 3);
    assert.equal(second.json.more, false);

    assert.equal((await srv.call('GET', '/v1/items?since=-1', { token: other.token })).status, 400);
    assert.equal((await srv.call('GET', '/v1/items?limit=0', { token: other.token })).status, 400);
  });

  it('keeps each account to its own items', async () => {
    const a = await registerAndLogin(srv);
    const b = await registerAndLogin(srv);
    await srv.call('PUT', '/v1/items/mine', { token: a.token, body: { version: 1, ciphertext: sealed('mine') } });
    const seen = await srv.call('GET', '/v1/items?since=0', { token: b.token });
    assert.equal(seen.json.items.length, 0);
    const clash = await srv.call('PUT', '/v1/items/mine', { token: b.token, body: { version: 1, ciphertext: sealed('theirs') } });
    assert.equal(clash.status, 200, 'the same item id in another account is a different item');
  });
});

describe('API: item limit, log and account deletion', () => {
  it('stops at the item limit', async () => {
    const srv = await startServer({ maxItemsPerAccount: 2 });
    try {
      const me = await registerAndLogin(srv);
      for (const id of ['a1', 'a2']) {
        const res = await srv.call('PUT', `/v1/items/${id}`, { token: me.token, body: { version: 1, ciphertext: sealed(id) } });
        assert.equal(res.status, 200);
      }
      const third = await srv.call('PUT', '/v1/items/a3', { token: me.token, body: { version: 1, ciphertext: sealed('a3') } });
      assert.equal(third.status, 413);
      const again = await srv.call('PUT', '/v1/items/a1', { token: me.token, body: { version: 2, ciphertext: sealed('a1b') } });
      assert.equal(again.status, 200, 'changing an existing item is still allowed');
    } finally {
      await srv.close();
    }
  });

  it('keeps a log without any content', async () => {
    const srv = await startServer();
    try {
      const me = await registerAndLogin(srv);
      await srv.call('PUT', '/v1/items/log1', { token: me.token, body: { version: 1, ciphertext: sealed('log1') } });
      await srv.call('DELETE', '/v1/items/log1?version=2', { token: me.token });
      const res = await srv.call('GET', '/v1/audit', { token: me.token });
      assert.equal(res.status, 200);
      const events = res.json.entries.map((e) => e.event);
      for (const wanted of ['account_created', 'login_ok', 'item_put', 'item_deleted']) {
        assert.ok(events.includes(wanted), `missing ${wanted}`);
      }
      assert.ok(!JSON.stringify(res.json).includes(sealed('log1')), 'the log holds no sealed text');
      assert.equal(events[0], 'item_deleted', 'newest first');
    } finally {
      await srv.close();
    }
  });

  it('deletes the account and everything with it, at once', async () => {
    const srv = await startServer();
    try {
      const me = await registerAndLogin(srv);
      await srv.call('PUT', '/v1/items/z1', { token: me.token, body: { version: 1, ciphertext: sealed('z1') } });
      const del = await srv.call('DELETE', '/v1/account', { token: me.token });
      assert.equal(del.status, 200);

      const after = await srv.call('GET', '/v1/items', { token: me.token });
      assert.equal(after.status, 401, 'the old token stops working at once');
      const login = await srv.call('POST', '/v1/session', { body: { accountId: me.accountId, authKey: me.authKey } });
      assert.equal(login.status, 401);
      assert.ok(!srv.store._dumpText().includes(me.accountId), 'nothing of the account is left');
    } finally {
      await srv.close();
    }
  });
});
