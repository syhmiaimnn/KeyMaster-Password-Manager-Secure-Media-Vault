'use strict';

// Shows what the database really holds. This is the evidence that the server
// is blind: you will see ids, numbers and scrambled text, and no password,
// title, note or key.
//
//   npm run dump                         prints every collection
//   npm run dump -- --find MySecret1     looks for a word in the whole database
//
// Long scrambled values are cut short on screen. The database is not changed.

require('dotenv').config({ quiet: true });

const mongoose = require('mongoose');

const COLLECTIONS = ['accounts', 'items', 'audit'];

function shorten(value) {
  if (typeof value === 'string' && value.length > 48) {
    return `${value.slice(0, 40)}... (${value.length} characters)`;
  }
  return value;
}

function shortRow(row) {
  const out = {};
  for (const [key, value] of Object.entries(row)) {
    out[key] = shorten(value instanceof Date ? value.toISOString() : value);
  }
  return out;
}

async function main() {
  const uri = process.env.MONGODB_URI;
  if (!uri) {
    throw new Error('MONGODB_URI is missing in the .env file.');
  }
  const wanted = (() => {
    const at = process.argv.indexOf('--find');
    return at >= 0 ? process.argv[at + 1] : null;
  })();

  const connection = await mongoose.createConnection(uri, { serverSelectionTimeoutMS: 15000 }).asPromise();
  console.log(`Database: ${connection.name}\n`);

  const everything = {};
  for (const name of COLLECTIONS) {
    everything[name] = await connection.collection(name).find({}).toArray();
  }

  if (wanted === null) {
    for (const name of COLLECTIONS) {
      const rows = everything[name];
      console.log(`== ${name} (${rows.length} rows) ==`);
      for (const row of rows.slice(0, 20)) {
        const { _id, ...rest } = row;
        console.log(JSON.stringify(shortRow(rest)));
      }
      if (rows.length > 20) console.log(`... and ${rows.length - 20} more`);
      console.log('');
    }
    console.log('Look at the "ciphertext" values: they are scrambled and cannot be read.');
  } else {
    // Look for the word as it is, and in the two ways a program might hide it.
    const text = JSON.stringify(everything);
    const asBase64 = Buffer.from(wanted, 'utf8').toString('base64').replace(/=+$/, '');
    const asHex = Buffer.from(wanted, 'utf8').toString('hex');
    const checks = [
      ['as written', wanted],
      ['as base64', asBase64],
      ['as hex', asHex],
    ];
    let total = 0;
    for (const [label, needle] of checks) {
      const count = text.split(needle).length - 1;
      total += count;
      console.log(`"${wanted}" ${label}: found ${count} time(s)`);
    }
    console.log(
      total === 0
        ? '\nNot found anywhere in the database: the server holds nothing readable.'
        : '\nFOUND. Something readable is stored. Tell your developer.',
    );
  }
  await connection.close();
}

main().catch((error) => {
  console.error('Could not read the database: ' + (error && error.message ? error.message : error));
  process.exit(1);
});
