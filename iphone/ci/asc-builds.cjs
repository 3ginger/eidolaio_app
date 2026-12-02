const fs = require('node:fs');
const crypto = require('node:crypto');

const APP_ID = '6758575496';
const BUNDLE_ID = 'io.eidola.app';
const ORIGIN = 'https://api.appstoreconnect.apple.com';

function assertVersion(version) {
  if (!/^\d+\.\d+(\.\d+)?$/.test(version || '')) throw new Error('Expected the verified archive version');
}

async function all(get, path) {
  const rows = [];
  const visited = new Set();
  while (path) {
    if (visited.has(path) || visited.size >= 100) throw new Error('Unexpected App Store Connect pagination');
    visited.add(path);
    const page = await get(path);
    rows.push(...page.data);
    path = page.links?.next;
  }
  return rows;
}

function highestBuild(builds, uploads) {
  const versions = [...builds.map(b => b.attributes.version), ...uploads.map(b => b.attributes.cfBundleVersion)];
  let highest = 0;
  for (const version of versions) {
    if (!/^[1-9]\d*$/.test(String(version)) || !Number.isSafeInteger(Number(version))) {
      throw new Error('App Store Connect contains a non-integer build number; review numbering manually.');
    }
    highest = Math.max(highest, Number(version));
  }
  return highest;
}

function assertNewBuild(candidate, highest) {
  if (!/^[1-9]\d*$/.test(String(candidate)) || !Number.isSafeInteger(Number(candidate)) || Number(candidate) <= highest) {
    throw new Error(`Build number must be an unused integer greater than ${highest}.`);
  }
  return Number(candidate);
}

function isValidationOnlyUpload(upload, files, candidate, version) {
  const attributes = upload.attributes;
  // altool --validate-app creates a buildUpload and sends analysis metadata,
  // but does not send the app binary or commit the upload for processing.
  return attributes.cfBundleVersion === String(candidate) &&
    attributes.cfBundleShortVersionString === version && attributes.platform === 'IOS' &&
    attributes.uploadedDate === null && attributes.state?.state === 'AWAITING_UPLOAD' &&
    Array.isArray(attributes.state.errors) && attributes.state.errors.length === 0 &&
    files.length > 0 && files.every(file =>
      ['ASSET_SPI', 'ASSET_DESCRIPTION'].includes(file.attributes.assetType) &&
      file.attributes.assetDeliveryState?.state === 'COMPLETE' &&
      Array.isArray(file.attributes.assetDeliveryState.errors) &&
      file.attributes.assetDeliveryState.errors.length === 0);
}

function appleClient() {
  for (const name of ['ASC_KEY_ID', 'ASC_ISSUER_ID', 'ASC_PRIVATE_KEY_PATH']) {
    if (!process.env[name]) throw new Error(`Missing ${name}`);
  }
  // Generate a fresh token for each request, including long processing waits.
  const key = fs.readFileSync(process.env.ASC_PRIVATE_KEY_PATH);
  return async function request(path, method = 'GET', data) {
    const now = Math.floor(Date.now() / 1000);
    const encode = obj => Buffer.from(JSON.stringify(obj)).toString('base64url');
    const payload = encode({alg: 'ES256', kid: process.env.ASC_KEY_ID, typ: 'JWT'}) + '.' +
      encode({iss: process.env.ASC_ISSUER_ID, iat: now, exp: now + 600, aud: 'appstoreconnect-v1'});
    const token = payload + '.' + crypto.sign('sha256', Buffer.from(payload), {
      key, dsaEncoding: 'ieee-p1363',
    }).toString('base64url');
    const url = new URL(path, ORIGIN);
    if (url.origin !== ORIGIN || !url.pathname.startsWith('/v1/')) throw new Error('Unexpected API pagination URL');
    const headers = {Authorization: `Bearer ${token}`};
    if (data) headers['Content-Type'] = 'application/json';
    const response = await fetch(url, {method, headers, body:data && JSON.stringify({data}), redirect:'error', signal:AbortSignal.timeout(60000)});
    if (!response.ok) throw new Error(`App Store Connect ${url.pathname}: HTTP ${response.status}`);
    return response.json();
  };
}

async function inspect(candidate, version) {
  const get = appleClient();
  const app = await get(`/v1/apps/${APP_ID}`);
  if (app.data.attributes.bundleId !== BUNDLE_ID) throw new Error('Unexpected Apple app identity');
  const [builds, uploads] = await Promise.all([
    all(get, `/v1/builds?filter[app]=${APP_ID}&limit=200`),
    all(get, `/v1/apps/${APP_ID}/buildUploads?limit=200`),
  ]);
  // New archives count every reservation, including validation-only records.
  const result = {appId: APP_ID, bundleId: BUNDLE_ID, highest: highestBuild(builds, uploads), checkedAt: new Date().toISOString(), builds: builds.length, uploads: uploads.length};
  if (candidate) {
    const validationOnly = [];
    for (const upload of uploads.filter(item => item.attributes.cfBundleVersion === String(candidate))) {
      const files = await all(get, `/v1/buildUploads/${encodeURIComponent(upload.id)}/buildUploadFiles?limit=200`);
      if (isValidationOnlyUpload(upload, files, candidate, version)) validationOnly.push(upload.id);
    }
    result.validationOnlyUploads = validationOnly;
    result.highestBlockingUpload = highestBuild(builds, uploads.filter(upload => !validationOnly.includes(upload.id)));
  }
  return result;
}

function processingState(page, build, version) {
  for (const row of page.data) {
    const related = name => page.included?.find(item => item.id === row.relationships?.[name]?.data?.id &&
      item.type === row.relationships?.[name]?.data?.type)?.attributes;
    const release = related('preReleaseVersion');
    if (release?.version !== version || release.platform !== 'IOS' || row.attributes.version !== String(build)) continue;
    const state = row.attributes.processingState;
    const detail = related('buildBetaDetail');
    if (state === 'FAILED' || state === 'INVALID') throw new Error('Apple processing ended with ' + state);
    return {version, build, id: row.id, processing: state, internal: detail?.internalBuildState,
      ready: state === 'VALID' && detail?.internalBuildState === 'IN_BETA_TESTING'};
  }
  return {version, build, ready: false, processing: 'AWAITING_APPLE'};
}

async function reportProcessing(build, version, uploadId) {
  assertNewBuild(build, 0);
  assertVersion(version);
  const get = appleClient();
  const params = new URLSearchParams({
    'filter[app]': APP_ID, 'filter[version]': build, include: 'preReleaseVersion,buildBetaDetail',
  });
  for (let attempt = 0; attempt < 40; attempt++) {
    if (uploadId) {
      const upload = await get(`/v1/buildUploads/${encodeURIComponent(uploadId)}`);
      if (upload.data.attributes.state?.state === 'FAILED') {
        throw new Error('Apple rejected the upload: ' + JSON.stringify(upload.data.attributes.state.errors));
      }
    }
    const page = await get('/v1/builds?' + params);
    const state = processingState(page, build, version);
    console.log(JSON.stringify(state));
    if (state.ready) {
      if (process.env.GITHUB_STEP_SUMMARY) fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY,
        `\nEidola **${version} (${build})** is VALID and IN_BETA_TESTING.\n\n[Open TestFlight](https://appstoreconnect.apple.com/apps/${APP_ID}/testflight/ios/${state.id})\n`);
      return;
    }
    if (attempt < 39) await new Promise(resolve => setTimeout(resolve, 30000));
  }
  throw new Error('Timed out waiting for internal TestFlight availability; check Apple processing before retrying delivery.');
}

async function main() {
  const [mode, candidate, version, uploadId] = process.argv.slice(2);
  if (mode === 'report-processing') return reportProcessing(candidate, version, uploadId);
  if (!['inspect', 'next', 'assert-free', 'assert-uploadable'].includes(mode)) throw new Error('Use inspect, next, assert-free, or assert-uploadable');
  if (mode === 'assert-uploadable') {
    assertNewBuild(candidate, 0);
    assertVersion(version);
  }
  const result = await inspect(mode === 'assert-uploadable' ? candidate : undefined, version);
  if (mode !== 'inspect') result.build = assertNewBuild(candidate || (mode === 'next' ? result.highest + 1 : ''), mode === 'assert-uploadable' ? result.highestBlockingUpload : result.highest);
  console.log(JSON.stringify(result, null, 2));
  if (process.env.GITHUB_OUTPUT && result.build) fs.appendFileSync(process.env.GITHUB_OUTPUT, `build=${result.build}\n`);
}
if (require.main === module) main().catch(error => { console.error(error.message); process.exitCode = 1; });
module.exports = {APP_ID, appleClient, inspect, highestBuild, assertNewBuild, isValidationOnlyUpload, all, assertVersion, processingState};
