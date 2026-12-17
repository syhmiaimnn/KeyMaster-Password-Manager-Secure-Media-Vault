'use strict';

// The MongoDB store. It offers exactly the methods of store_memory.js.
//
// Three collections:
//   accounts  one row per account: the account id, the salt and scrypt hash of
//             the login key, and a counter (seq) that numbers every change
//   items     one row per synced item: its id, version, deleted flag, the
//             sealed text and the change number. The sealed text is
//             AES-256-GCM output made on the phone. The server cannot open it.
//   audit     what happened to the account (login, write, delete), with no
//             content. Rows expire after 90 days.
//
// There is no collection for keys. No key of any kind ever reaches the server:
// the keys are made on the phone from the recovery phrase.

const AUDIT_DAYS = 90;

// [connection] is a Mongoose connection (see index.js and the Atlas test).
function createMongoStore(connection) {
  const { Schema } = require('mongoose');

  const accountSchema = new Schema(
    {
      accountId: { type: String, required: true, unique: true },
      salt: { type: String, required: true },
      hash: { type: String, required: true },
      seq: { type: Number, default: 0 },
      createdAt: { type: Date, default: Date.now },
    },
    { versionKey: false, collection: 'accounts' },
  );

  const itemSchema = new Schema(
    {
      accountId: { type: String, required: true },
      itemId: { type: String, required: true },
      version: { type: Number, required: true },
      deleted: { type: Boolean, default: false },
      ciphertext: { type: String, default: '' },
      seq: { type: Number, required: true },
      updatedAt: { type: Date, default: Date.now },
    },
    { versionKey: false, collection: 'items' },
  );
  itemSchema.index({ accountId: 1, itemId: 1 }, { unique: true });
  itemSchema.index({ accountId: 1, seq: 1 });

  const auditSchema = new Schema(
    {
      accountId: { type: String, required: true, index: true },
      at: { type: Date, default: Date.now },
      event: { type: String, required: true },
      detail: { type: String, default: '' },
    },
    { versionKey: false, collection: 'audit' },
  );
  auditSchema.index({ at: 1 }, { expireAfterSeconds: AUDIT_DAYS * 24 * 3600 });

  // Models belong to this one connection, so the tests can use their own.
  const Account = connection.model('KmAccount', accountSchema);
  const Item = connection.model('KmItem', itemSchema);
  const Audit = connection.model('KmAudit', auditSchema);

  function publicItem(row) {
    return {
      id: row.itemId,
      version: row.version,
      deleted: row.deleted,
      ciphertext: row.ciphertext,
      seq: row.seq,
    };
  }

  function isDuplicate(error) {
    return Boolean(error) && error.code === 11000;
  }

  return {
    kind: 'mongo',

    // Builds the indexes. Call once after connecting.
    async ready() {
      await Promise.all([Account.init(), Item.init(), Audit.init()]);
    },

    async close() {
      await connection.close();
    },

    async createAccount({ accountId, salt, hash }) {
      try {
        await Account.create({ accountId, salt, hash });
        return true;
      } catch (error) {
        if (isDuplicate(error)) return false;
        throw error;
      }
    },

    async getAccount(accountId) {
      const row = await Account.findOne({ accountId }).lean();
      if (!row) return null;
      return { accountId, salt: row.salt, hash: row.hash, seq: row.seq };
    },

    async deleteAccount(accountId) {
      const result = await Account.deleteOne({ accountId });
      await Item.deleteMany({ accountId });
      await Audit.deleteMany({ accountId });
      return result.deletedCount === 1;
    },

    async listItems(accountId, since, limit) {
      const account = await Account.findOne({ accountId }).lean();
      const latestSeq = account ? account.seq : 0;
      const rows = await Item.find({ accountId, seq: { $gt: since } })
        .sort({ seq: 1 })
        .limit(limit + 1)
        .lean();
      return {
        items: rows.slice(0, limit).map(publicItem),
        more: rows.length > limit,
        latestSeq,
      };
    },

    async getItem(accountId, itemId) {
      const row = await Item.findOne({ accountId, itemId }).lean();
      return row ? publicItem(row) : null;
    },

    async countItems(accountId) {
      return Item.countDocuments({ accountId });
    },

    // Last write wins by version. The change number comes from an atomic
    // counter on the account, so two writes never get the same number.
    async putItem(accountId, itemId, { version, deleted, ciphertext }) {
      const account = await Account.findOneAndUpdate(
        { accountId },
        { $inc: { seq: 1 } },
        { returnDocument: 'after' },
      ).lean();
      if (!account) return { ok: false, noAccount: true };
      const seq = account.seq;

      const fields = {
        version,
        deleted,
        ciphertext: deleted ? '' : ciphertext,
        seq,
        updatedAt: new Date(),
      };

      // An existing row is replaced only when this version is higher.
      const updated = await Item.updateOne(
        { accountId, itemId, version: { $lt: version } },
        { $set: fields },
      );
      if (updated.matchedCount === 1) return { ok: true, seq };

      // No such row yet: create it. If another request created it first, the
      // unique index refuses, and the row that is there now is the answer.
      try {
        await Item.create({ accountId, itemId, ...fields });
        return { ok: true, seq };
      } catch (error) {
        if (!isDuplicate(error)) throw error;
      }
      const current = await Item.findOne({ accountId, itemId }).lean();
      return { ok: false, current: current ? publicItem(current) : null };
    },

    async addAudit(accountId, event, detail) {
      await Audit.create({ accountId, event, detail: detail || '' });
    },

    async listAudit(accountId, limit) {
      const rows = await Audit.find({ accountId })
        .sort({ at: -1 })
        .limit(limit)
        .lean();
      return rows.map((row) => ({
        at: row.at.toISOString(),
        event: row.event,
        detail: row.detail,
      }));
    },
  };
}

module.exports = { createMongoStore };
