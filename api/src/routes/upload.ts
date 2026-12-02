import { getMany } from '../services/db.js'
import { Router } from 'express'
import multer from 'multer'
import { requireAuth } from '../middleware/auth.js'
import { deleteOwnedPhoto, delivery, mediaFailure, receivePhoto, retryOne } from '../services/media.js'

const router = Router()
const maxFileSize = 10 * 1024 * 1024
const allowedTypes = ['image/jpeg','image/png','image/gif','image/webp']
const upload = multer({storage:multer.memoryStorage(),limits:{fileSize:maxFileSize,files:1}})

router.post('/', requireAuth, upload.single('file'), async (req,res,next) => {
  if (!req.file) return res.status(400).json({error:'No file uploaded'})
  try {
    const asset = await receivePhoto(req.file.buffer,req.userId!)
    res.json({...asset,name:req.file.originalname})
  } catch (error) { if (!mediaFailure(error,res)) next(error) }
})
router.get('/media/:key', async (req,res,next) => {
  res.set('Cache-Control','private, no-store')
  try { res.redirect(302,await delivery(req.params.key)) }
  catch (error) { if (!mediaFailure(error,res)) next(error) }
})
router.delete('/:key', requireAuth, async (req,res,next) => {
  try { await deleteOwnedPhoto(req.params.key as string,req.userId!); res.json({success:true}) }
  catch (error) { if (!mediaFailure(error,res)) next(error) }
})
router.get('/status', requireAuth, async (req,res,next) => {
  res.set('Cache-Control','private, no-store')
  try { res.json(await getMany("SELECT key,status,created_at AS \"createdAt\" FROM eidola.media_assets WHERE owner_id=$1 AND (object_path LIKE 'uploads/%' OR reviewed_at IS NOT NULL) AND status IN ('pending','rejected') ORDER BY created_at DESC LIMIT 50",[req.userId])) }
  catch(error) { next(error) }
})
router.post('/:key/retry', requireAuth, async (req,res,next) => {
  try { res.json({processed:await retryOne(req.params.key as string,req.userId)}) }
  catch(error) { if (!mediaFailure(error,res)) next(error) }
})
router.get('/review-pending', async (req,res,next) => {
  const secret=process.env.CRON_SECRET
  if(!secret || req.headers.authorization!=='Bearer '+secret) return res.sendStatus(401)
  try {
    const results = await Promise.allSettled(Array.from({length:3}, () => retryOne()))
    const failure = results.find(result => result.status === 'rejected')
    if (failure?.status === 'rejected') throw failure.reason
    res.json({processed:results.filter(result => result.status === 'fulfilled' && result.value).length})
  }
  catch(error) { if (!mediaFailure(error,res)) next(error) }
})
router.get('/config', (_req,res) => { res.json({maxFileSize,allowedTypes,endpoint:'/api/upload'}) })
export default router
