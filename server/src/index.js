'use strict';

// Starts the blind sync server.
//
//   npm start               uses MongoDB (the address is in the .env file)
//   npm run start:memory    keeps everything in memory, for a first try

require('dotenv').config({ quiet: true });

const os = require('node:os');

const { loadConfig, checkConfig } = require('./config');
const { createApp, SERVER_NAME, SERVER_VERSION } = require('./app');
const { createMemoryStore } = require('./store_memory');

function lanAddresses() {
  const found = [];
  for (const list of Object.values(os.networkInterfaces())) {
    for (const entry of list || []) {
      if (entry.family === 'IPv4' && !entry.internal) found.push(entry.address);
    }
  }
  return found;
}

async function makeStore(config, useMemory) {
  if (useMemory) {
    console.log('Using the MEMORY store. Everything is lost when the server stops.');
    return createMemoryStore();
  }
  const mongoose = require('mongoose');
  const { createMongoStore } = require('./store_mongo');
  console.log('Connecting to MongoDB...');
  const connection = await mongoose
    .createConnection(config.mongoUri, { serverSelectionTimeoutMS: 15000 })
    .asPromise();
  const store = createMongoStore(connection);
  await store.ready();
  console.log(`Connected to MongoDB (database "${connection.name}").`);
  return store;
}

async function main() {
  const useMemory = process.argv.includes('--memory');
  const config = loadConfig();
  checkConfig(config, { needMongo: !useMemory });

  const store = await makeStore(config, useMemory);
  const app = createApp({ store, config });

  const server = app.listen(config.port, config.host, () => {
    console.log(`${SERVER_NAME} ${SERVER_VERSION} is listening on port ${config.port}.`);
    console.log('Open this address in the phone browser to test it (it should say ok):');
    const addresses = lanAddresses();
    if (addresses.length === 0) {
      console.log(`  http://localhost:${config.port}/health`);
    }
    for (const address of addresses) {
      console.log(`  http://${address}:${config.port}/health`);
    }
    console.log('In the app, use the same address without /health. Stop with Ctrl+C.');
  });

  const stop = async () => {
    console.log('Stopping...');
    server.close();
    try {
      await store.close();
    } catch (_) {
      // Nothing more to do.
    }
    process.exit(0);
  };
  process.on('SIGINT', stop);
  process.on('SIGTERM', stop);
}

main().catch((error) => {
  console.error('\nThe server could not start:\n' + (error && error.message ? error.message : error));
  process.exit(1);
});
