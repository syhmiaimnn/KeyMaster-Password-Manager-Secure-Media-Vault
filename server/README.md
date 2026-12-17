# KeyMaster blind sync server (Tier 3 prototype)

A small Node.js server that stores **sealed items only**. The phone locks every
password and note with a key made from the 12 recovery words before sending it.
The server never receives a PIN, a vault key, the recovery words or a readable
item. It holds, for each account: an id, a slow hash of a login key, and for
each item a version number, a "deleted" flag and a block of ciphertext.

## Run it

1. Install Node.js 20 or newer (https://nodejs.org, the LTS version).
2. In this folder:  `npm install`
3. Copy `.env.example` to `.env` and fill in `MONGODB_URI` and `JWT_SECRET`
   (the file explains how).
4. `npm start`. The window prints an address for the phone, for example
   `http://192.168.1.20:3000`. Open `.../health` in the phone's browser: it
   should say `"ok": true`.

No database yet? `npm run start:memory` keeps everything in memory (lost when
the server stops). It is for trying the app only.

## Check it

| Command | What it does |
| --- | --- |
| `npm test` | 31 tests of the API and of the in-memory store. No database needed. |
| `npm run test:mongo` | The same store checks against your Atlas database, in a throw-away database named `keymaster_test_...` that is dropped afterwards. Needs `MONGODB_URI`. |
| `npm run dump` | Prints what the database holds (accounts, items, audit log). Every item shows ciphertext only. |
| `npm run dump -- --find hello` | Looks for the text `hello` in the database, as written, as base64 and as hex. It must find nothing. |

## Interface (all JSON, under `/v1`)

| Request | Answer |
| --- | --- |
| `GET /health` | `{ok, name, version, store}` |
| `POST /v1/accounts` `{accountId, authKey}` | 201 created, 409 already there |
| `POST /v1/session` `{accountId, authKey}` | `{token, expiresInSeconds}` (15 min). 401 for an unknown account or a wrong key (same answer). 429 after 5 wrong keys (15 min lock) |
| `GET /v1/items?since=N&limit=` | `{items:[{id,version,deleted,ciphertext,seq}], more, latestSeq}` |
| `PUT /v1/items/:id` `{version, ciphertext}` | 200 `{ok, seq}`, or 409 `version_conflict` with the newer item (last write wins by version) |
| `DELETE /v1/items/:id?version=N` | leaves a marker with no ciphertext |
| `GET /v1/audit?limit=` | what happened to the account (events and times, never content) |
| `DELETE /v1/account` | removes the account and every item |

## Protection

- Login key hashed with scrypt (N=2^15, r=8, p=1) and a random salt per account.
- Login tokens are short-lived (HS256), signed with `JWT_SECRET`.
- Per-account lockout, per-address rate limits, `helmet` headers, a 100 kb body
  limit, at most 65,536 characters of ciphertext per item and 5,000 items per
  account.
- Audit log in the database, deleted automatically after 90 days.

## Limits of this prototype

- It speaks plain `http`. That is acceptable on your own Wi-Fi for a demo. A
  server on the internet must sit behind HTTPS (the app refuses plain `http`
  to any address that is not on a private network).
- The server can see how many items an account has, their sizes, ids, versions
  and times. It cannot see their content.
- A server that is malicious (or whose database is rolled back) can hide the
  newest changes. It cannot read or forge an item, because every item is sealed
  with a key it does not have and tied to its account, id and version.
