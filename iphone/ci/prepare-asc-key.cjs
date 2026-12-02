const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');

for (const name of ['ASC_PRIVATE_KEY_P8', 'ASC_KEY_ID', 'ASC_ISSUER_ID', 'RUNNER_TEMP', 'GITHUB_ENV']) {
  if (!process.env[name]) throw new Error(`Missing ${name}`);
}
if (!/^[A-Z0-9]+$/.test(process.env.ASC_KEY_ID)) throw new Error('Invalid ASC_KEY_ID');
const key = crypto.createPrivateKey(process.env.ASC_PRIVATE_KEY_P8);
if (key.asymmetricKeyType !== 'ec' || key.asymmetricKeyDetails.namedCurve !== 'prime256v1') throw new Error('Expected an App Store Connect ES256 key');
const directory = path.join(process.env.RUNNER_TEMP, 'eidola-asc');
const file = path.join(directory, `AuthKey_${process.env.ASC_KEY_ID}.p8`);
fs.mkdirSync(directory, {mode: 0o700, recursive: true});
fs.writeFileSync(file, process.env.ASC_PRIVATE_KEY_P8, {mode: 0o600});
fs.appendFileSync(process.env.GITHUB_ENV, `API_PRIVATE_KEYS_DIR=${directory}\nASC_PRIVATE_KEY_PATH=${file}\n`);
console.log('App Store Connect key prepared in temporary storage.');
