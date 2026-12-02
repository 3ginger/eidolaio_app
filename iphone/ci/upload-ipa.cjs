const fs = require('node:fs');
const path = require('node:path');
const {APP_ID, appleClient, inspect, assertNewBuild, assertVersion} = require('./asc-builds.cjs');

function orderedParts(operations, size) {
  const parts = [...operations].sort((a, b) => a.offset - b.offset);
  let offset = 0;
  for (const part of parts) {
    if (part.method !== 'PUT' || new URL(part.url).protocol !== 'https:' ||
        part.offset !== offset || !Number.isSafeInteger(part.length) || part.length <= 0) {
      throw new Error('Unexpected Apple upload operation');
    }
    offset += part.length;
  }
  if (!parts.length || offset !== size) throw new Error('Upload operations do not cover the verified IPA');
  return parts;
}

async function deliver(file, build, version) {
  assertVersion(version);
  const ipa = fs.readFileSync(file);
  const state = await inspect(build, version);
  assertNewBuild(build, state.highestBlockingUpload);
  if (state.validationOnlyUploads.length > 1) throw new Error('Ambiguous validation reservations');
  const request = appleClient();
  const parent = (type, id) => ({data:{type, id}});
  let uploadId = state.validationOnlyUploads[0];
  if (!uploadId) {
    const created = await request('/v1/buildUploads', 'POST', {
      type:'buildUploads', attributes:{cfBundleVersion:build, cfBundleShortVersionString:version, platform:'IOS'},
      relationships:{app:parent('apps', APP_ID)},
    });
    uploadId = created.data.id;
  }
  console.log('Confirmed Apple upload reservation:', uploadId);
  const reserved = await request('/v1/buildUploadFiles', 'POST', {
    type:'buildUploadFiles',
    attributes:{fileName:path.basename(file), fileSize:ipa.length, uti:'com.apple.ipa', assetType:'ASSET'},
    relationships:{buildUpload:parent('buildUploads', uploadId)},
  });
  const asset = reserved.data;
  const parts = orderedParts(asset.attributes.uploadOperations, ipa.length);
  for (const [index, part] of parts.entries()) {
    const headers = Object.fromEntries((part.requestHeaders || []).map(h => [h.name, h.value]));
    // The object store receives only Apple's part headers, never the API bearer token.
    const response = await fetch(part.url, {
      method:'PUT', headers, body:ipa.subarray(part.offset, part.offset + part.length),
      redirect:'error', signal:AbortSignal.timeout(180000),
    });
    if (!response.ok) throw new Error('Apple storage returned HTTP ' + response.status);
    console.log('Uploaded IPA part %d of %d', index + 1, parts.length);
  }
  // A lost commit response must be reconciled using read-only Apple status.
  // Never automatically retry the reservation or commit with an uncertain outcome.
  await request('/v1/buildUploadFiles/' + encodeURIComponent(asset.id), 'PATCH', {
    type:'buildUploadFiles', id:asset.id, attributes:{uploaded:true},
  });
  const receipt = 'Apple accepted the IPA file commit for ' + version + ' (' + build + '), upload ' + uploadId;
  console.log(receipt);
  if (process.env.GITHUB_OUTPUT) fs.appendFileSync(process.env.GITHUB_OUTPUT, `upload_id=${uploadId}\n`);
  if (process.env.GITHUB_STEP_SUMMARY) fs.appendFileSync(process.env.GITHUB_STEP_SUMMARY, receipt + '\n');
}

if (require.main === module) deliver(...process.argv.slice(2)).catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
module.exports = {orderedParts};
