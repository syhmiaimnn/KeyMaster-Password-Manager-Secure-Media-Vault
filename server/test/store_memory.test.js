'use strict';

const { createMemoryStore } = require('../src/store_memory');
const { describeStoreContract } = require('./contract');

describeStoreContract('memory', async () => createMemoryStore());
