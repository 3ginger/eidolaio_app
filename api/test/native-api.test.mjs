import assert from 'node:assert/strict'
import { generateKeyPairSync, randomUUID, sign } from 'node:crypto'
import { once } from 'node:events'
import { test } from 'node:test'

// Run against a migrated, disposable PostGIS database with npm run test:integration.
test('iPhone requests round-trip through Clerk middleware, HTTP and PostGIS', async t => {
  const db = new URL(process.env.POSTGRES_URL)
  assert.ok(['localhost', '127.0.0.1', '[::1]'].includes(db.hostname))
  assert.equal(db.pathname, '/eidola_integration')
  process.env.NODE_ENV = 'test'
  process.env.ADMIN_EMAILS = ''
  const issuer = 'https://clerk.eidola.invalid'
  const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 })
  process.env.CLERK_JWT_KEY = publicKey.export({ type: 'spki', format: 'pem' })
  process.env.CLERK_PUBLISHABLE_KEY = 'pk_test_' + Buffer.from('clerk.eidola.invalid$').toString('base64')
  process.env.CLERK_SECRET_KEY = 'sk_test_local_fixture'
  function token(user) {
    const now = Math.floor(Date.now() / 1000)
    const encode = value => Buffer.from(JSON.stringify(value)).toString('base64url')
    const header = encode({ alg: 'RS256', typ: 'JWT', kid: 'fixture' })
    const claims = encode({ sub: user, sid: 'sess_' + user, iss: issuer, iat: now, nbf: now, exp: now + 120 })
    const payload = header + '.' + claims
    return payload + '.' + sign('RSA-SHA256', Buffer.from(payload), privateKey).toString('base64url')
  }

  const { default: app } = await import('../dist/index.js')
  const { default: pool } = await import('../dist/services/db.js')
  const server = app.listen(0, '127.0.0.1')
  await once(server, 'listening')
  const users = ['author', 'visitor'].map(role => 'user_' + role + randomUUID())
  const [author, visitor] = users.map(token)
  t.after(async () => {
    await new Promise(resolve => server.close(resolve))
    try {
      await pool.query('DELETE FROM eidola.posts WHERE user_id IN (SELECT id FROM eidola.users WHERE clerk_user_id = ANY($1))', [users])
      await pool.query('DELETE FROM eidola.media_assets WHERE owner_id IN (SELECT id FROM eidola.users WHERE clerk_user_id = ANY($1))', [users])
      await pool.query('DELETE FROM eidola.users WHERE clerk_user_id = ANY($1)', [users])
    } finally {
      await pool.end()
    }
  })

  async function request(path, actor, { method = 'GET', body, status = 200 } = {}) {
    const headers = {}
    if (actor) headers.Authorization = 'Bearer ' + actor
    if (body) headers['Content-Type'] = 'application/json'
    const response = await fetch('http://127.0.0.1:' + server.address().port + '/api/' + path, {
      method, headers, body: body && JSON.stringify(body)
    })
    const result = await response.json()
    assert.equal(response.status, status, method + ' ' + path + ' ' + JSON.stringify(result))
    return result
  }
  const post = (path, actor, body, status = 200) => request(path, actor, { method: 'POST', body, status })

  for (const origin of ['https://eidola.io', 'https://unrelated.invalid']) {
    const health = await fetch('http://127.0.0.1:' + server.address().port + '/api/health', {
      headers: { Origin: origin }
    })
    assert.equal(health.headers.get('access-control-allow-origin'), origin === 'https://eidola.io' ? origin : null)
  }
  await request('user/me', null, { status: 401 })
  const profiles = await Promise.all(Array.from({ length: 4 }, () => request('user/me', author)))
  assert.ok(profiles.every(profile => profile.id === profiles[0].id))
  const name = profiles[0].username
  assert.match(name, /^[a-z]+-finder-[0-9]{5}$/)
  const previous = 'user_' + randomUUID()
  await pool.query('UPDATE eidola.users SET previous_generated_username=$1 WHERE id=$2',[previous,profiles[0].id])
  assert.equal((await request('user/'+previous,author)).username,name)
  await request('user/'+previous+'/posts',author)
  await request('user/me', visitor)
  await post('user/' + name + '/follow', visitor)
  const mediaBase = 'https://api.eidola.io/api/upload/media/'
  async function fixtureImage(owner, status = 'approved') {
    const key = randomUUID()
    await pool.query("INSERT INTO eidola.media_assets(key,owner_id,status,object_path,content_type,bytes) SELECT $1,id,$3,'uploads/'||$1,'image/jpeg',1 FROM eidola.users WHERE clerk_user_id=$2", [key,owner,status])
    return mediaBase + key
  }
  const imageUrl = await fixtureImage(users[0])
  const visitorImage = await fixtureImage(users[1])
  const blockedImage = await fixtureImage(users[0], 'rejected')
  const blockedKey = blockedImage.slice(mediaBase.length)
  await request('upload/status', null, {status:401})
  const ownStatus = (await request('upload/status', author)).find(upload => upload.key === blockedKey)
  assert.equal(ownStatus.status, 'rejected')
  assert.deepEqual(Object.keys(ownStatus).sort(), ['createdAt','key','status'])
  assert.ok(!(await request('upload/status', visitor)).some(upload => upload.key === blockedKey))
  await request('user/me', author, {method:'PATCH',body:{avatarUrl:blockedImage},status:422})
  await post('posts', author, {type:'persistent',imageUrl,thumbnailUrl:blockedImage},422)
  await post('posts', author, {type:'persistent',imageUrl,userDrawing:{dataUrl:blockedImage}},422)
  await post('posts', author, { type:'persistent',imageUrl: blockedImage },422)
  await post('posts', visitor, { type:'persistent',imageUrl },422)
  await post('posts', author, { type:'persistent',imageUrl:'https://example.invalid/unreviewed' },400)
  const location = { lat: 0, lng: 25 }
  const { id } = await post('posts', author, { type: 'persistent', imageUrl, location, tags: ['faces'] }, 201)
  const path = 'posts/' + id
  assert.deepEqual((await request(path, visitor)).location, location)
  assert.deepEqual((await request('posts', visitor)).posts.find(p => p.id === id).location, location)
  assert.ok((await request('feed', visitor)).posts.some(p => p.id === id))
  assert.ok((await request('feed/map?lat=0&lng=25', visitor)).some(p => p.id === id))
  await post(path + '/like', visitor)
  const comment = await post(path + '/comments', visitor, { content: 'I see a face' }, 201)
  await post(path + '/comments/' + comment.id + '/like', author)
  assert.equal((await request(path + '/comments', visitor))[0].likesCount, 1)
  assert.equal((await request(path, visitor)).likesCount, 1)
  await post('chain/' + id + '/join', visitor, { photoUrl: visitorImage, userLat: 0, userLng: 26 }, 400)
  await post('chain/' + id + '/join', visitor, { photoUrl: visitorImage, userDrawing: {dataUrl:visitorImage}, userLat: 0, userLng: 25 }, 201)
  const chain = await request('chain/' + id, author)
  assert.equal(chain.totalEntries, 1)
  assert.deepEqual(chain.entries[0].userDrawing,{dataUrl:visitorImage})

  for (const kind of ['persistent', 'temporary']) {
    for (const enabled of [false, true]) {
      const created = await post('posts', author, {
        type: kind, imageUrl, location, isChallenge: enabled, challengeType: 'text',
        challengeDifficulty: 'easy', userCaption: 'Two eyes'
      }, 201)
      const record = await request('posts/' + created.id, author)
      assert.equal(record.type, kind)
      assert.equal(record.isChallenge, enabled)
      assert.equal(record.challengeType, enabled ? 'text' : null)
      assert.equal(record.expiresAt, null)
      assert.deepEqual(record.location, location)
      const matching = (await request('posts?type=challenge', visitor)).posts
      assert.equal(matching.some(item => item.id === created.id), enabled)
      const published = (await request('feed', visitor)).posts
      assert.ok(published.some(item => item.id === created.id))
    }
  }

  for (const type of ['text', 'draw']) {
    const drawing = { dataUrl: imageUrl }
    const challenge = await post('posts', author, {
      type: 'challenge', imageUrl, isChallenge: true, challengeType: type,
      challengeDifficulty: 'easy', userCaption: 'face', userDrawing: drawing
    }, 201)
    const base = 'challenges/' + challenge.id
    const answer = type === 'text' ? { textGuess: 'face' } : { drawingData: { dataUrl: visitorImage } }
    const before = await request('user/me', author)
    assert.equal((await request('posts/' + challenge.id, author)).isOwner, true)
    const ownAnswer = type === 'text' ? answer : { drawingData: drawing }
    const rejected = await post(base + '/submit', author, ownAnswer, 403)
    assert.match(rejected.error, /own challenge/)
    assert.equal((await request('user/me', author)).points, before.points)
    assert.equal((await request('posts/' + challenge.id, author)).submissionsCount, 0)
    assert.equal((await request(base + '/leaderboard', author)).totalSubmissions, 0)
    const submission = await post(base + '/submit', visitor, answer, 201)
    assert.equal(submission.rank, 1)
    const feedCard = (await request('feed',visitor)).posts.find(item => item.id === challenge.id)
    assert.equal(feedCard.submissionsCount,1)
    assert.equal(feedCard.hasSubmitted,true)
    assert.equal(feedCard.challengeType,type)
    const saved = await request(base + '/my-submission', visitor)
    assert.deepEqual(saved.drawingData, answer.drawingData ?? null)
    assert.equal(saved.textGuess, answer.textGuess ?? null)
    assert.equal((await request(base + '/leaderboard', visitor)).totalSubmissions, 1)
    await post(base + '/submit', visitor, answer, 400)
  }

  assert.ok((await request('notifications', author)).unreadCount > 0)
  await post('notifications/read-all', author)
  assert.equal((await request('notifications/count', author)).count, 0)
  await post(path + '/report', visitor, { reason: 'other' })
  await request('admin/reports', visitor, { status: 403 })
  await pool.query('UPDATE eidola.users SET is_admin = true WHERE clerk_user_id = $1', [users[0]])
  const reports = await request('admin/reports', author)
  assert.ok(reports.reports.some(report => report.postId === id))
  await t.test('media quotas apply before parsing, storage and live moderation', async () => {
    const { receivePhoto } = await import('../dist/services/media.js')
    const { inspectPhoto } = await import('../dist/services/moderation.js')
    await assert.rejects(inspectPhoto(Buffer.alloc(0)), /disabled in tests/)
    const owner = profiles[0].id
    const base = 'http://127.0.0.1:' + server.address().port + '/api/upload'
    const upload = actor => fetch(base,{method:'POST',headers:actor ? {Authorization:'Bearer '+actor} : {}})
    // Hold admitted requests at the input reader, before storage or moderation.
    let release, ready
    const gate = new Promise(resolve => { release = resolve })
    const bothStarted = new Promise(resolve => { ready = resolve })
    let started = 0
    const held = Array.from({length:2}, () => receivePhoto(async () => {
      if (++started === 2) ready()
      await gate
      return Buffer.alloc(0)
    },owner))
    const finished = Promise.allSettled(held)
    try {
      await bothStarted
      const burst = await Promise.all(Array.from({length:100}, () => upload(author)))
      for (const response of burst) {
        assert.equal(response.status,429)
        assert.ok(Number(response.headers.get('Retry-After')) >= 1)
      }
      assert.equal((await upload(visitor)).status,400)
      assert.equal((await upload(null)).status,401)
    } finally { release(); await finished }
    for (let i=2; i<10; i++) assert.equal((await upload(author)).status,400)
    const minute = await upload(author)
    assert.equal(minute.status,429)
    assert.ok(Number(minute.headers.get('Retry-After')) <= 60)
    await post('posts',author,{type:'persistent',imageUrl,userDrawing:{dataUrl:'data:image/png;base64,YQ=='}},429)
    const pending = (await fixtureImage(users[0],'pending')).slice(mediaBase.length)
    await post('upload/'+pending+'/retry',author,undefined,429)
    const asset = await pool.query('SELECT status,attempts FROM eidola.media_assets WHERE key=$1',[pending])
    assert.deepEqual(asset.rows,[{status:'pending',attempts:0}])
    await pool.query("UPDATE eidola.media_admissions SET started_at=now()-interval '1 hour' WHERE owner_id=$1",[owner])
    await pool.query("INSERT INTO eidola.media_admissions(id,owner_id,started_at) SELECT gen_random_uuid(),$1,now()-interval '1 hour' FROM generate_series(1,90)",[owner])
    const daily = await upload(author)
    assert.equal(daily.status,429)
    assert.ok(Number(daily.headers.get('Retry-After')) > 22 * 3600)
    await pool.query("UPDATE eidola.media_admissions SET started_at=now()-interval '25 hours' WHERE owner_id=$1",[owner])
    assert.equal((await upload(author)).status,400)
  })

})
