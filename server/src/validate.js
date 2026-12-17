'use strict';

// Strict checks on everything a client sends. Anything that does not match
// exactly is refused with 400, so odd input never reaches the database.

const ACCOUNT_ID = /^[0-9a-f]{32}$/;
const ITEM_ID = /^[A-Za-z0-9_.-]{1,64}$/;
const BASE64 = /^[A-Za-z0-9+/]+={0,2}$/;

function isAccountId(value) {
  return typeof value === 'string' && ACCOUNT_ID.test(value);
}

function isItemId(value) {
  return typeof value === 'string' && ITEM_ID.test(value);
}

// The login key: base64 text of exactly 32 bytes. Returns the bytes, or null.
function parseAuthKey(value) {
  if (typeof value !== 'string' || value.length !== 44) return null;
  if (!BASE64.test(value)) return null;
  const bytes = Buffer.from(value, 'base64');
  if (bytes.length !== 32) return null;
  // Refuse a spelling that does not decode back to the same text.
  if (bytes.toString('base64') !== value) return null;
  return bytes;
}

// A whole number from 1 up to the largest safe integer.
function parseVersion(value) {
  if (typeof value === 'string' && /^[0-9]{1,16}$/.test(value)) {
    value = Number(value);
  }
  if (!Number.isSafeInteger(value) || value < 1) return null;
  return value;
}

// A sealed item as base64 text. A nonce (12) and a tag (16) alone are 28 bytes,
// which is 40 characters, so anything shorter cannot be a sealed item.
function parseCiphertext(value, maxChars) {
  if (typeof value !== 'string') return null;
  if (value.length < 40 || value.length > maxChars) return null;
  if (!BASE64.test(value)) return null;
  return value;
}

// since and limit for the item list.
function parseSince(value) {
  if (value === undefined) return 0;
  if (typeof value !== 'string' || !/^[0-9]{1,15}$/.test(value)) return null;
  return Number(value);
}

function parseLimit(value, fallback, max) {
  if (value === undefined) return fallback;
  if (typeof value !== 'string' || !/^[0-9]{1,4}$/.test(value)) return null;
  const n = Number(value);
  if (n < 1) return null;
  return Math.min(n, max);
}

module.exports = {
  isAccountId,
  isItemId,
  parseAuthKey,
  parseVersion,
  parseCiphertext,
  parseSince,
  parseLimit,
};
