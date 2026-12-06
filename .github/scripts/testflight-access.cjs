const {APP_ID, appleClient, all, assertNewBuild} = require('../../iphone/ci/asc-builds.cjs');

async function inspect(get, build, groupMembers) {
  assertNewBuild(build, 0);
  const builds = await all(get, `/v1/builds?filter[app]=${APP_ID}&filter[version]=${build}`);
  for (const row of builds) {
    const path = '/v1/builds/' + encodeURIComponent(row.id);
    const train = (await get(path + '/preReleaseVersion')).data.attributes;
    if (train.platform !== 'IOS' || train.version !== '1.0') continue;
    const detail = (await get(path + '/buildBetaDetail')).data.attributes;
    const groups = await all(get, `/v1/betaGroups?filter[builds]=${row.id}&limit=200`);
    const individuals = await all(get, path + '/relationships/individualTesters?limit=200');
    const testers = new Set(individuals.map(t => t.id));
    return {testers, report: {
      build, version: train.version, id: row.id, expired: row.attributes.expired,
      processing: row.attributes.processingState, expires: row.attributes.expirationDate,
      internal: detail.internalBuildState, external: detail.externalBuildState,
      audience: row.attributes.buildAudienceType, minimumOS: row.attributes.minOsVersion,
      individualTesters: testers.size,
      groups: groups.map(group => {
        const members = groupMembers.get(group.id);
        if (!members) throw new Error('Unexpected group for Eidola build');
        for (const tester of members) testers.add(tester.id);
        return {name: group.attributes.name, internal: group.attributes.isInternalGroup, testers: members.length};
      })
    }};
  }
  throw new Error('No iOS 1.0 build ' + build);
}

async function main() {
  const get = appleClient();
  const groups = await all(get, `/v1/betaGroups?filter[app]=${APP_ID}&limit=200`);
  const members = new Map();
  for (const group of groups) {
    const testers = await all(get, `/v1/betaGroups/${group.id}/relationships/betaTesters?limit=200`);
    members.set(group.id, testers);
    console.log('APP GROUP', JSON.stringify({name: group.attributes.name, internal: group.attributes.isInternalGroup,
      allBuilds: group.attributes.hasAccessToAllBuilds, testers: testers.length}));
  }
  // App-scoped tester data omits names, email addresses and hardware identifiers.
  const testers = await all(get, `/v1/betaTesters?filter[apps]=${APP_ID}&fields[betaTesters]=state,inviteType,appDevices&limit=200`);
  for (const person of testers) {
    const {state, inviteType, appDevices} = person.attributes;
    const groupsForTester = groups.filter(group => members.get(group.id).some(row => row.id === person.id));
    console.log('APPLE TESTER', JSON.stringify({groups: groupsForTester.map(group => group.attributes.name),
      state, inviteType, devices: appDevices?.map(({platform, osVersion, appBuildVersion}) => ({platform, osVersion, appBuildVersion}))}));
  }
  const [candidate, reference] = await Promise.all(process.argv.slice(2).map(build => inspect(get, build, members)));
  for (const result of [reference, candidate]) console.log('APPLE BUILD', JSON.stringify(result.report));
  console.log('Reference testers missing from candidate assignments:',
    [...reference.testers].filter(t => !candidate.testers.has(t)).length);
}

main().catch(error => { console.error(error.message); process.exitCode = 1; });
