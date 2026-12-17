'use strict';

const express = require('express');
const helmet = require('helmet');
const { rateLimit } = require('express-rate-limit');

const { hashAuthKey, verifyAuthKey, signToken, verifyToken } = require('./auth');
const {
  isAccountId,
  isItemId,
  parseAuthKey,
  parseVersion,
  parseCiphertext,
  parseSince,
  parseLimit,
} = require('./validate');

const SERVER_NAME = 'keymaster-blind-server';
const SERVER_VERSION = '1.0.0';
const WINDOW_MS = 15 * 60 * 1000;

function fail(res, status, error, message) {
  return res.status(status).json({ error, message });
}

// Builds the web application. It never opens a port by itself, so the tests
// can start it on any free one. [store] is store_memory.js or store_mongo.js.
function createApp({ store, config }) {
  const app = express();
  app.disable('x-powered-by');
  app.use(helmet());
  app.use(express.json({ limit: '100kb' }));

  const tooMany = (req, res) =>
    fail(res, 429, 'too_many_requests', 'Too many requests. Wait a while and try again.');
  const limiter = (limit) =>
    rateLimit({
      windowMs: WINDOW_MS,
      limit,
      standardHeaders: true,
      legacyHeaders: false,
      handler: tooMany,
    });
  const registerLimiter = limiter(config.registerLimit);
  const loginLimiter = limiter(config.loginLimit);
  const apiLimiter = limiter(config.apiLimit);

  // Wrong login keys in a row, per account. Kept in memory: a restart clears
  // it, which is fine for this prototype.
  const failures = new Map(); // accountId -> { count, lockedUntil }

  function lockedFor(accountId) {
    const entry = failures.get(accountId);
    if (!entry || !entry.lockedUntil) return 0;
    const left = entry.lockedUntil - Date.now();
    if (left <= 0) {
      failures.delete(accountId);
      return 0;
    }
    return Math.ceil(left / 1000);
  }

  function noteFailure(accountId) {
    const entry = failures.get(accountId) || { count: 0, lockedUntil: 0 };
    entry.count += 1;
    if (entry.count >= config.lockAfterFailures) {
      entry.lockedUntil = Date.now() + config.lockSeconds * 1000;
      entry.count = 0;
    }
    failures.set(accountId, entry);
  }

  async function audit(accountId, event, detail) {
    try {
      await store.addAudit(accountId, event, detail);
    } catch (_) {
      // A failed log line must never break the request.
    }
  }

  // ---------------------------------------------------------------
  // Open routes
  // ---------------------------------------------------------------

  app.get('/health', (req, res) => {
    res.json({
      ok: true,
      name: SERVER_NAME,
      version: SERVER_VERSION,
      store: store.kind,
      time: new Date().toISOString(),
    });
  });

  // Create an account. The phone sends an account id and a login key, both
  // made from the recovery phrase. The server cannot work backwards from them.
  app.post('/v1/accounts', registerLimiter, async (req, res) => {
    const body = req.body || {};
    const authKey = parseAuthKey(body.authKey);
    if (!isAccountId(body.accountId) || !authKey) {
      return fail(res, 400, 'bad_request', 'The account id or the login key is not valid.');
    }
    const { salt, hash } = await hashAuthKey(authKey);
    const created = await store.createAccount({ accountId: body.accountId, salt, hash });
    if (!created) {
      return fail(res, 409, 'account_exists', 'This account already exists.');
    }
    await audit(body.accountId, 'account_created', '');
    return res.status(201).json({ ok: true });
  });

  // Log in. One answer for "no such account" and "wrong key".
  app.post('/v1/session', loginLimiter, async (req, res) => {
    const body = req.body || {};
    const authKey = parseAuthKey(body.authKey);
    if (!isAccountId(body.accountId) || !authKey) {
      return fail(res, 400, 'bad_request', 'The account id or the login key is not valid.');
    }
    const accountId = body.accountId;

    const wait = lockedFor(accountId);
    if (wait > 0) {
      return fail(res, 429, 'locked', `Too many wrong logins. Try again in ${wait} seconds.`);
    }

    const account = await store.getAccount(accountId);
    const good = await verifyAuthKey(authKey, account);
    if (!good) {
      if (account) {
        noteFailure(accountId);
        await audit(accountId, 'login_failed', '');
      }
      return fail(res, 401, 'bad_credentials', 'The account or the login key is wrong.');
    }

    failures.delete(accountId);
    await audit(accountId, 'login_ok', '');
    const token = signToken(accountId, config.jwtSecret, config.tokenSeconds);
    return res.json({ token, expiresInSeconds: config.tokenSeconds });
  });

  // ---------------------------------------------------------------
  // Routes that need a login token
  // ---------------------------------------------------------------

  async function requireLogin(req, res, next) {
    const header = req.get('authorization') || '';
    const match = /^Bearer ([A-Za-z0-9._-]+)$/.exec(header);
    const accountId = match ? verifyToken(match[1], config.jwtSecret) : null;
    if (!accountId || !isAccountId(accountId)) {
      return fail(res, 401, 'unauthorized', 'Log in again.');
    }
    // A deleted account stops working at once, not when its token runs out.
    const account = await store.getAccount(accountId);
    if (!account) {
      return fail(res, 401, 'unauthorized', 'Log in again.');
    }
    req.accountId = accountId;
    return next();
  }

  app.use('/v1/items', apiLimiter, requireLogin);
  app.use('/v1/audit', apiLimiter, requireLogin);
  app.use('/v1/account', apiLimiter, requireLogin);

  // Everything that changed after change number [since]. The phone keeps the
  // highest number it saw and asks only for newer ones next time.
  app.get('/v1/items', async (req, res) => {
    const since = parseSince(req.query.since);
    const limit = parseLimit(req.query.limit, 200, 500);
    if (since === null || limit === null) {
      return fail(res, 400, 'bad_request', 'since or limit is not valid.');
    }
    const page = await store.listItems(req.accountId, since, limit);
    return res.json(page);
  });

  // Save one sealed item. Accepted only when its version is higher than the
  // saved one (last write wins). Otherwise the saved one is returned, so the
  // phone can take it.
  app.put('/v1/items/:id', async (req, res) => {
    const body = req.body || {};
    const version = parseVersion(body.version);
    const ciphertext = parseCiphertext(body.ciphertext, config.maxCiphertextChars);
    if (!isItemId(req.params.id) || version === null || !ciphertext) {
      return fail(res, 400, 'bad_request', 'The item id, version or sealed text is not valid.');
    }
    const existing = await store.getItem(req.accountId, req.params.id);
    if (!existing) {
      const count = await store.countItems(req.accountId);
      if (count >= config.maxItemsPerAccount) {
        return fail(res, 413, 'too_many_items', 'This account has reached its item limit.');
      }
    }
    const result = await store.putItem(req.accountId, req.params.id, {
      version,
      deleted: false,
      ciphertext,
    });
    if (result.noAccount) {
      return fail(res, 401, 'unauthorized', 'Log in again.');
    }
    if (!result.ok) {
      return res.status(409).json({
        error: 'version_conflict',
        message: 'A newer version is already saved.',
        current: result.current,
      });
    }
    await audit(req.accountId, 'item_put', req.params.id);
    return res.json({ ok: true, seq: result.seq });
  });

  // Delete one item. The row stays as a "deleted" marker with no content, so
  // the phone's other devices learn about the deletion.
  app.delete('/v1/items/:id', async (req, res) => {
    const version = parseVersion(req.query.version);
    if (!isItemId(req.params.id) || version === null) {
      return fail(res, 400, 'bad_request', 'The item id or the version is not valid.');
    }
    const existing = await store.getItem(req.accountId, req.params.id);
    if (!existing) {
      const count = await store.countItems(req.accountId);
      if (count >= config.maxItemsPerAccount) {
        return fail(res, 413, 'too_many_items', 'This account has reached its item limit.');
      }
    }
    const result = await store.putItem(req.accountId, req.params.id, {
      version,
      deleted: true,
      ciphertext: '',
    });
    if (result.noAccount) {
      return fail(res, 401, 'unauthorized', 'Log in again.');
    }
    if (!result.ok) {
      return res.status(409).json({
        error: 'version_conflict',
        message: 'A newer version is already saved.',
        current: result.current,
      });
    }
    await audit(req.accountId, 'item_deleted', req.params.id);
    return res.json({ ok: true, seq: result.seq });
  });

  // The account's own log: what happened and when, never any content.
  app.get('/v1/audit', async (req, res) => {
    const limit = parseLimit(req.query.limit, 50, 200);
    if (limit === null) {
      return fail(res, 400, 'bad_request', 'limit is not valid.');
    }
    const entries = await store.listAudit(req.accountId, limit);
    return res.json({ entries });
  });

  // Delete the account and everything saved for it.
  app.delete('/v1/account', async (req, res) => {
    await store.deleteAccount(req.accountId);
    return res.json({ ok: true });
  });

  // ---------------------------------------------------------------
  // Mistakes
  // ---------------------------------------------------------------

  app.use((req, res) => fail(res, 404, 'not_found', 'There is nothing at this address.'));

  // eslint-disable-next-line no-unused-vars
  app.use((error, req, res, next) => {
    if (error && error.type === 'entity.too.large') {
      return fail(res, 413, 'too_large', 'The request is too large.');
    }
    if (error && error.type === 'entity.parse.failed') {
      return fail(res, 400, 'bad_json', 'The request is not valid JSON.');
    }
    console.error('Server error:', error && error.message ? error.message : error);
    return fail(res, 500, 'server_error', 'Something went wrong on the server.');
  });

  return app;
}

module.exports = { createApp, SERVER_NAME, SERVER_VERSION };
