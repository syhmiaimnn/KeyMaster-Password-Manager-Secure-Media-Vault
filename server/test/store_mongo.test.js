'use strict';

// Runs the same checks as the memory store, on your real MongoDB Atlas.
//
//   npm run test:mongo
//
// It needs MONGODB_URI in the .env file. Every run uses its own throw-away
// database (named keymaster_test_...). At the end the test empties it by
// dropping its collections one by one, which MongoDB then removes as an empty
// database. (An Atlas user with "Read and write to any database" may drop
// collections but not a whole database, so "dropDatabase" is not used.)
// Your real data is never touched. Without MONGODB_URI the test is skipped.

require('dotenv').config({ quiet: true });

const { describe } = require('node:test');
const mongoose = require('mongoose');

const { createMongoStore } = require('../src/store_mongo');
const { describeStoreContract } = require('./contract');

const uri = process.env.MONGODB_URI_TEST || process.env.MONGODB_URI;

// Drops every collection of the throw-away database.
async function emptyDatabase(connection) {
  const infos = await connection.db.listCollections({}, { nameOnly: true }).toArray();
  for (const info of infos) {
    try {
      await connection.db.dropCollection(info.name);
    } catch (err) {
      // "ns not found" means it is already gone, which is fine.
      if (!(err && (err.code === 26 || err.codeName === 'NamespaceNotFound'))) {
        throw err;
      }
    }
  }
}

if (!uri) {
  describe('store contract: mongo', { skip: 'MONGODB_URI is not set' }, () => {});
} else {
  let counter = 0;
  const dbBase = `keymaster_test_${Date.now().toString(36)}`;

  describeStoreContract('mongo', async () => {
    counter += 1;
    const connection = await mongoose
      .createConnection(uri, {
        dbName: `${dbBase}_${counter}`,
        serverSelectionTimeoutMS: 15000,
      })
      .asPromise();
    const store = createMongoStore(connection);
    const close = store.close.bind(store);
    // Empty the throw-away database before closing.
    store.close = async () => {
      try {
        await emptyDatabase(connection);
      } finally {
        await close();
      }
    };
    return store;
  });
}