'use strict';

const crypto = require('node:crypto');
const jwt = require('jsonwebtoken');

// What the server keeps about a login key.
//
// The phone sends a 32-byte login key that it derived from the recovery phrase.
// That key is already as strong as the phrase (128 bits), so it cannot be
// guessed. The server still never stores it: it stores scrypt(loginKey, salt),
// so a copy of the database does not even contain a usable login key.

const SCRYPT = { N: 1 << 15, r: 8, p: 1, maxmem: 64 * 1024 * 1024 };
const HASH_BYTES = 32;
const SALT_BYTES = 16;

function scrypt(secret, salt) {
  return new Promise((resolve, reject) => {
    crypto.scrypt(secret, salt, HASH_BYTES, SCRYPT, (error, derived) => {
      if (error) reject(error);
      else resolve(derived);
    });
  });
}

// Returns { salt, hash }, both as base64 text, ready to store.
async function hashAuthKey(authKey) {
  const salt = crypto.randomBytes(SALT_BYTES);
  const hash = await scrypt(authKey, salt);
  return { salt: salt.toString('base64'), hash: hash.toString('base64') };
}

// A login attempt for an account that does not exist still does the same work,
// so the answer time does not reveal which account ids exist.
const DUMMY = {
  salt: crypto.randomBytes(SALT_BYTES),
  hash: crypto.randomBytes(HASH_BYTES),
};

async function verifyAuthKey(authKey, record) {
  const salt = record ? Buffer.from(record.salt, 'base64') : DUMMY.salt;
  const expected = record ? Buffer.from(record.hash, 'base64') : DUMMY.hash;
  const actual = await scrypt(authKey, salt);
  const same =
    expected.length === actual.length && crypto.timingSafeEqual(expected, actual);
  return Boolean(record) && same;
}

const ISSUER = 'keymaster-blind-server';

function signToken(accountId, secret, seconds) {
  return jwt.sign({}, secret, {
    algorithm: 'HS256',
    subject: accountId,
    issuer: ISSUER,
    expiresIn: seconds,
  });
}

// Returns the account id, or null when the token is wrong, changed or old.
function verifyToken(token, secret) {
  try {
    const payload = jwt.verify(token, secret, {
      algorithms: ['HS256'],
      issuer: ISSUER,
    });
    return typeof payload.sub === 'string' ? payload.sub : null;
  } catch (_) {
    return null;
  }
}

module.exports = { hashAuthKey, verifyAuthKey, signToken, verifyToken };
