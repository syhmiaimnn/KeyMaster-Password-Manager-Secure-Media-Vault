'use strict';

// All settings come from environment variables (the .env file), with safe
// defaults. Nothing secret is written in the code.

function toInt(text, fallback) {
  if (text === undefined || text === null || text === '') return fallback;
  const value = Number.parseInt(String(text), 10);
  return Number.isFinite(value) ? value : fallback;
}

function loadConfig(env = process.env) {
  return {
    port: toInt(env.PORT, 3000),
    // 0.0.0.0 lets a phone on the same Wi-Fi reach the server.
    host: env.HOST || '0.0.0.0',
    mongoUri: env.MONGODB_URI || '',
    jwtSecret: env.JWT_SECRET || '',
    // How long a login token works.
    tokenSeconds: toInt(env.TOKEN_SECONDS, 900),
    // Largest number of items one account may keep (tombstones count).
    maxItemsPerAccount: toInt(env.MAX_ITEMS, 5000),
    // Wrong login keys in a row before an account is locked for a while.
    lockAfterFailures: toInt(env.LOCK_AFTER, 5),
    lockSeconds: toInt(env.LOCK_SECONDS, 900),
    // Requests allowed per 15 minutes from one address.
    loginLimit: toInt(env.LOGIN_LIMIT, 30),
    registerLimit: toInt(env.REGISTER_LIMIT, 10),
    apiLimit: toInt(env.API_LIMIT, 600),
    // Longest sealed item the server accepts, in characters of base64.
    maxCiphertextChars: toInt(env.MAX_CIPHERTEXT, 65536),
  };
}

// Throws a plain-language error when something needed is missing.
function checkConfig(config, { needMongo }) {
  if (!config.jwtSecret || config.jwtSecret.length < 32) {
    throw new Error(
      'JWT_SECRET is missing or too short. Put a random value of at least ' +
        '32 characters in the .env file (see .env.example).',
    );
  }
  if (needMongo && !config.mongoUri) {
    throw new Error(
      'MONGODB_URI is missing. Put your MongoDB Atlas connection string in ' +
        'the .env file (see .env.example), or start with: npm run start:memory',
    );
  }
}

module.exports = { loadConfig, checkConfig, toInt };
