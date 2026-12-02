import { createHash, randomUUID } from 'node:crypto'
import sharp from 'sharp'
import { getOne, query, transaction } from './db.js'
import { MediaLimitError, reserveMedia, runReservedMedia } from './mediaLimits.js'
import { inspectPhoto } from './moderation.js'
import type { Response } from 'express'

export const mediaBase = 'https://api.eidola.io/api/upload/media/'
const storageGateway = 'https://jyghawmcludsvpjgnnhn.supabase.co/functions/v1/eidola-media/'
export class MediaError extends Error {
  constructor(readonly status: number, message: string) { super(message) }
}
export function mediaFailure(error: unknown, res: Response): boolean {
  if (error instanceof MediaLimitError) {
    res.set('Retry-After',String(error.retryAfter)).set('Cache-Control','no-store').status(429).json({error:error.message})
    return true
  }
  if (!(error instanceof MediaError)) return false
  res.status(error.status).json({ error: error.message })
  return true
}
async function storage(key: string, method: string, bytes?: Buffer, review = false) {
  const token = process.env.EIDOLA_MEDIA_TOKEN
  if (!token) throw new MediaError(503, 'Photo storage is unavailable.')
  return fetch(storageGateway + encodeURIComponent(key) + (review ? '?review=1' : ''), {
    method, headers: { Authorization: 'Bearer ' + token }, body: bytes ? new Uint8Array(bytes) : undefined,
    signal: AbortSignal.timeout(25000)
  })
}
export async function delivery(key: string): Promise<string> {
  if (!/^[\w-]{8,128}$/.test(key)) throw new MediaError(404, 'Photo unavailable.')
  const r = await storage(key, 'GET')
  if (!r.ok) throw new MediaError(r.status === 404 ? 404 : 503, 'Photo unavailable.')
  const result = await r.json() as { url?: string }
  if (!result.url?.startsWith('https://jyghawmcludsvpjgnnhn.supabase.co/storage/v1/object/sign/eidola-media/')) throw new MediaError(503, 'Photo unavailable.')
  return result.url
}
export async function requireOwnedMedia(url: unknown, owner: number) {
  if (typeof url !== 'string' || !url.startsWith(mediaBase)) throw new MediaError(400, 'Upload the photo before publishing.')
  const key = url.slice(mediaBase.length)
  const row = await getOne('SELECT 1 FROM eidola.media_assets WHERE key=$1 AND owner_id=$2 AND status=\'approved\'', [key, owner])
  if (!row) throw new MediaError(422, 'This photo is unavailable for publishing.')
}
export async function receivePhoto(readInput: () => Buffer | Promise<Buffer>, owner: number) {
  const permit = await transaction(client => reserveMedia(client,owner))
  return runReservedMedia(permit,async () => processPhoto(await readInput(),owner))
}

async function processPhoto(input: Buffer, owner: number) {
  let jpeg: Buffer
  try {
    const photo = sharp(input, { limitInputPixels: 48000000, failOn: 'error' })
    const info = await photo.metadata()
    if (!['jpeg','png','gif','webp'].includes(info.format ?? '') || (info.pages ?? 1) !== 1) {
      throw new Error('Unsupported photo')
    }
    jpeg = await photo.rotate().resize({width:2400,height:2400,fit:'inside',withoutEnlargement:true})
      .flatten({background:'#fff'}).jpeg({quality:90}).toBuffer()
  } catch { throw new MediaError(400, 'Choose a still JPEG, PNG, GIF or WebP photo.') }
  const key = randomUUID()
  const hash = createHash('sha256').update(jpeg).digest('hex')
  const inserted = await query(`INSERT INTO eidola.media_assets(key,owner_id,status,object_path,bytes,content_type,sha256,retry_at)
    VALUES ($1,$2,'pending',$3,$4,'image/jpeg',$5,now()+interval '2 minutes')
    ON CONFLICT (owner_id,sha256) WHERE object_path LIKE 'uploads/%' DO NOTHING RETURNING key`,
    [key,owner,'uploads/'+key,jpeg.length,hash])
  if (!inserted.rowCount) {
    const previous = await getOne<{key:string;status:string}>(
      "SELECT key,status FROM eidola.media_assets WHERE owner_id=$1 AND sha256=$2 AND object_path LIKE 'uploads/%'",[owner,hash])
    if (previous?.status === 'approved') return {url:mediaBase+previous.key,key:previous.key,size:jpeg.length}
    if (previous?.status === 'rejected') throw new MediaError(422,'Your photo was rejected by the content check.')
    throw new MediaError(409,'This photo is being checked. Please try again shortly.')
  }
  const stored = await storage(key, 'PUT', jpeg)
  if (!stored.ok) {
    await query("DELETE FROM eidola.media_assets WHERE key=$1 AND status='pending'",[key])
    throw new MediaError(503, 'Photo storage is unavailable. Please retry.')
  }
  await finishReview(key,jpeg)
  return { url: mediaBase + key, key, size: jpeg.length }
}

async function finishReview(key:string, jpeg:Buffer, initialStatus: 'approved' | 'pending' = 'pending') {
  let review
  try { review = await inspectPhoto(jpeg) } catch {
    throw new MediaError(503, 'Your photo is private. The content check could not finish. Please retry.')
  }
  const rejected = review.categories.length > 0
  await query('UPDATE eidola.media_assets SET status=$2,categories=$3,reviewed_at=now() WHERE key=$1 AND status=$4',
    [key, rejected ? 'rejected' : 'approved', review.categories, initialStatus])
  if (rejected) throw new MediaError(422, 'Your photo was rejected by the content check.')
}

export async function retryOne(key?: string, owner?: number) {
  const claim = await transaction(async client => {
    const {rows:[asset]} = await client.query<{key:string;status:'pending'|'approved';owner_id:number}>(`
      SELECT key,status,owner_id FROM eidola.media_assets WHERE retry_at <= now() AND owner_id IS NOT NULL
        AND ((status='pending' AND object_path LIKE 'uploads/%')
          OR ($1::text IS NULL AND status='approved' AND object_path LIKE 'legacy/%' AND reviewed_at IS NULL))
        AND ($1::text IS NULL OR key=$1 AND owner_id=$2)
        ORDER BY (status='pending') DESC, retry_at FOR UPDATE SKIP LOCKED LIMIT 1`,[key ?? null,owner ?? null])
    if (!asset) return null
    let permit: string
    try {
      permit = await reserveMedia(client,asset.owner_id)
    } catch (error) {
      if (!(error instanceof MediaLimitError)) throw error
      await client.query("UPDATE eidola.media_assets SET retry_at=now()+$2 * interval '1 second' WHERE key=$1",[asset.key,error.retryAfter])
      return error
    }
    await client.query("UPDATE eidola.media_assets SET retry_at=now()+interval '5 minutes', attempts=attempts+1 WHERE key=$1",[asset.key])
    return {asset,permit}
  })
  if (!claim) return false
  if (claim instanceof MediaLimitError) {
    if (key) throw claim
    return false
  }
  return runReservedMedia(claim.permit,() => reviewStoredPhoto(claim.asset))
}

async function reviewStoredPhoto(pending: {key:string;status:'pending'|'approved'}) {
  const bytes = pending.status === 'approved'
    ? await fetch(await delivery(pending.key), {signal:AbortSignal.timeout(25000)})
    : await storage(pending.key,'GET',undefined,true)
  if(bytes.status === 404 && pending.status === 'pending') {
    await query("DELETE FROM eidola.media_assets WHERE key=$1 AND status='pending'",[pending.key])
    return true
  }
  if(!bytes.ok) throw new MediaError(503,'Photo storage is unavailable.')
  const image = Buffer.from(await bytes.arrayBuffer())
  const jpeg = bytes.headers.get('content-type')?.split(';')[0] === 'image/jpeg'
    ? image
    : await sharp(image, {limitInputPixels:48000000}).rotate().flatten({background:'#fff'}).jpeg({quality:90}).toBuffer()
  try { await finishReview(pending.key,jpeg,pending.status) }
  catch(e) { if (!(e instanceof MediaError && e.status===422)) throw e }
  return true
}
export async function checkedDrawing(input: unknown, owner: number) {
  if (input == null) return null
  if (typeof input !== 'object' || !('dataUrl' in input) || typeof input.dataUrl !== 'string')
    throw new MediaError(400,'Invalid drawing.')
  if (input.dataUrl.startsWith(mediaBase)) {
    await requireOwnedMedia(input.dataUrl, owner)
    return {dataUrl:input.dataUrl}
  }
  const match = /^data:image\/(?:jpeg|png|webp);base64,([A-Za-z0-9+/=]+)$/.exec(input.dataUrl)
  if (!match) throw new MediaError(400, 'Invalid drawing.')
  return {dataUrl:(await receivePhoto(() => Buffer.from(match[1],'base64'),owner)).url}
}
export async function deleteOwnedPhoto(key: string, owner: number) {
  const removed = await query("UPDATE eidola.media_assets SET status='rejected' WHERE key=$1 AND owner_id=$2 RETURNING key",[key,owner])
  if (!removed.rowCount) throw new MediaError(404,'Photo unavailable.')
  if (!(await storage(key,'DELETE')).ok) throw new MediaError(503,'Please retry deletion.')
  await query("DELETE FROM eidola.media_assets WHERE key=$1 AND owner_id=$2 AND status='rejected'",[key,owner])
}
