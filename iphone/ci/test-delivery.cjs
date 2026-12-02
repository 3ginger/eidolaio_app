const {test} = require('node:test');
const assert = require('node:assert/strict');
const {highestBuild, assertNewBuild, all, assertVersion, processingState, isValidationOnlyUpload} = require('./asc-builds.cjs');
const {orderedParts} = require('./upload-ipa.cjs');

test('new numbers include unfinished upload reservations and reject duplicates', () => {
  const highest = highestBuild([{attributes:{version:'66'}}], [{attributes:{cfBundleVersion:'69'}}]);
  assert.equal(assertNewBuild(highest + 1, highest), 70);
  for (const n of ['66', '69', '1.1', '-1', '9007199254740992']) assert.throws(() => assertNewBuild(n, highest));
  assert.throws(() => highestBuild([{attributes:{version:'1.2'}}], []));
});

test('all pages are checked; pagination loops fail closed', async () => {
  const pages = {'/first':{data:[1],links:{next:'/second'}}, '/second':{data:[2]}};
  assert.deepEqual(await all(async path => pages[path], '/first'), [1, 2]);
  await assert.rejects(all(async () => ({data:[],links:{next:'/loop'}}), '/loop'), /pagination/);
});

test('native 1.0 and three component marketing versions are accepted', () => {
  for (const version of ['1.0', '1.0.1']) assert.doesNotThrow(() => assertVersion(version));
  for (const version of ['', '1.0\n', '1.0;echo', '1']) assert.throws(() => assertVersion(version));
});

function page(processing = 'VALID', internal = 'IN_BETA_TESTING', version = '1.0', platform = 'IOS') {
  return {data:[{id:'new-build',attributes:{version:'67',processingState:processing},relationships:{
    preReleaseVersion:{data:{type:'preReleaseVersions',id:'release'}},
    buildBetaDetail:{data:{type:'buildBetaDetails',id:'beta'}},
  }}],included:[{type:'preReleaseVersions',id:'release',attributes:{version,platform}},
    {type:'buildBetaDetails',id:'beta',attributes:{internalBuildState:internal}}]};
}

test('success requires the exact iOS version and build to be available internally', () => {
  assert.equal(processingState(page(), '67', '1.0').ready, true);
  assert.equal(processingState(page(), '66', '1.0').ready, false);
  assert.equal(processingState(page('VALID','IN_BETA_TESTING','2.0'), '67', '1.0').ready, false);
  assert.equal(processingState(page('VALID','IN_BETA_TESTING','1.0','MAC_OS'), '67', '1.0').ready, false);
  assert.equal(processingState(page('PROCESSING'), '67', '1.0').ready, false);
  assert.equal(processingState(page('VALID','READY_FOR_BETA_TESTING'), '67', '1.0').ready, false);
  for (const status of ['INVALID','FAILED']) assert.throws(() => processingState(page(status), '67', '1.0'), /Apple processing/);
});

test('only metadata-only validation reservations can be reused', () => {
  const upload = {attributes:{cfBundleVersion:'67',cfBundleShortVersionString:'1.0',platform:'IOS',
    uploadedDate:null,state:{state:'AWAITING_UPLOAD',errors:[]}}};
  const files = [{attributes:{assetType:'ASSET_SPI',assetDeliveryState:{state:'COMPLETE',errors:[]}}}];
  assert.equal(isValidationOnlyUpload(upload, files, '67','1.0'), true);
  assert.equal(isValidationOnlyUpload(upload, [], '67','1.0'), false);
  files[0].attributes.assetType = 'ASSET';
  assert.equal(isValidationOnlyUpload(upload, files, '67','1.0'), false);
});

test('Apple upload operations must cover the entire IPA exactly', () => {
  const a = {method:'PUT',url:'https://apple-storage.example/part',offset:0,length:4};
  const b = {...a,offset:4,length:6};
  assert.deepEqual(orderedParts([b,a],10),[a,b]);
  for (const parts of [[], [a], [a,{...b,offset:3}], [a,{...b,length:5}], [{...a,method:'POST'},b], [{...a,url:'http://example.com'},b]]) {
    assert.throws(() => orderedParts(parts,10));
  }
});
