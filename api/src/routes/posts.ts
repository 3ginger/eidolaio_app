import { Router, Request, Response } from 'express'
import { requireAuth, optionalAuth } from '../middleware/auth.js'
import { query, getOne, getMany, transaction } from '../services/db.js'
import { checkedDrawing, requireOwnedMedia, mediaFailure } from '../services/media.js'
import { createNotification } from './notifications.js'
import { POINTS, calculateConfessionPoints } from '../config/points.js'

const router = Router()

interface PostRow {
  id: number
  user_id: number
  type: string
  title: string | null
  description: string | null
  image_url: string
  thumbnail_url: string | null
  is_nsfw: boolean
  user_marked_nsfw: boolean
  moderation_status: string
  moderation_score: object | null
  latitude: number | null
  longitude: number | null
  address: string | null
  user_drawing: object | null
  user_caption: string | null
  is_challenge: boolean
  challenge_type: string | null
  challenge_difficulty: string | null
  chain_parent_id: number | null
  likes_count: number
  comments_count: number
  checkins_count: number
  submissions_count: number
  sus_count: number
  real_count: number
  is_busted: boolean
  expires_at: string | null
  created_at: string
  updated_at: string
  username: string
  display_name: string | null
  avatar_url: string | null
  is_liked: boolean
  is_sus: boolean
  is_real: boolean
}

// Get all posts (with pagination)
router.get('/', optionalAuth, async (req: Request, res: Response) => {
  try {
    const page = parseInt(req.query.page as string) || 1
    const limit = parseInt(req.query.limit as string) || 20
    const offset = (page - 1) * limit
    const type = req.query.type as string | undefined

    let whereClause = 'WHERE 1=1'
    const params: unknown[] = []
    let paramIndex = 1

    // Filter by type if specified
    if (type === 'challenge') {
      whereClause += " AND (p.is_challenge = true OR p.type = 'challenge')"
    } else if (type) {
      whereClause += ` AND p.type = $${paramIndex++}`
      params.push(type)
    }

    // Exclude expired temporary posts and test user posts
    whereClause += ` AND (p.expires_at IS NULL OR p.expires_at > NOW())`
    whereClause += ` AND COALESCE(u.is_test_user, false) = false`

    const posts = await getMany<PostRow>(
      `SELECT p.*, ST_Y(p.location::geometry) AS latitude, ST_X(p.location::geometry) AS longitude,
              u.username, u.display_name, u.avatar_url,
              ${req.userId ? `EXISTS(SELECT 1 FROM eidola.likes WHERE post_id = p.id AND user_id = $${paramIndex}) as is_liked` : 'false as is_liked'},
              ${req.userId ? `EXISTS(SELECT 1 FROM eidola.sus WHERE post_id = p.id AND user_id = $${paramIndex}) as is_sus` : 'false as is_sus'},
              ${req.userId ? `EXISTS(SELECT 1 FROM eidola.real_votes WHERE post_id = p.id AND user_id = $${paramIndex++}) as is_real` : 'false as is_real'}
       FROM eidola.posts p
       JOIN eidola.users u ON p.user_id = u.id
       ${whereClause}
       ORDER BY p.created_at DESC
       LIMIT $${paramIndex++} OFFSET $${paramIndex}`,
      [...params, ...(req.userId ? [req.userId] : []), limit, offset]
    )

    res.json({
      posts: posts.map(formatPost),
      page,
      hasMore: posts.length === limit
    })
  } catch (error) {
    console.error('Error fetching posts:', error)
    res.status(500).json({ error: 'Failed to fetch posts' })
  }
})

// Get single post
router.get('/:id', optionalAuth, async (req: Request, res: Response) => {
  try {
    const postId = parseInt(req.params.id as string)

    const post = await getOne<PostRow & { is_owner: boolean; poster_is_test_user: boolean; has_submitted: boolean }>(
      `SELECT p.*, ST_Y(p.location::geometry) AS latitude, ST_X(p.location::geometry) AS longitude,
              u.username, u.display_name, u.avatar_url,
              COALESCE(u.is_test_user, false) as poster_is_test_user,
              ${req.userId ? 'EXISTS(SELECT 1 FROM eidola.likes WHERE post_id = p.id AND user_id = $2) as is_liked' : 'false as is_liked'},
              ${req.userId ? 'EXISTS(SELECT 1 FROM eidola.sus WHERE post_id = p.id AND user_id = $2) as is_sus' : 'false as is_sus'},
              ${req.userId ? 'EXISTS(SELECT 1 FROM eidola.real_votes WHERE post_id = p.id AND user_id = $2) as is_real' : 'false as is_real'},
              ${req.userId ? 'p.user_id = $2 as is_owner' : 'false as is_owner'},
              ${req.userId ? 'EXISTS(SELECT 1 FROM eidola.challenge_submissions WHERE challenge_id = p.id AND user_id = $2) as has_submitted' : 'false as has_submitted'}
       FROM eidola.posts p
       JOIN eidola.users u ON p.user_id = u.id
       WHERE p.id = $1`,
      req.userId ? [postId, req.userId] : [postId]
    )

    if (!post) {
      return res.status(404).json({ error: 'Post not found' })
    }

    // Hide test user posts from non-owners
    if (post.poster_is_test_user && !post.is_owner) {
      return res.status(404).json({ error: 'Post not found' })
    }

    // Get tags
    const tags = await getMany<{ name: string }>(
      `SELECT t.name FROM eidola.tags t
       JOIN eidola.post_tags pt ON t.id = pt.tag_id
       WHERE pt.post_id = $1`,
      [postId]
    )

    res.json({
      ...formatPost(post),
      tags: tags.map(t => t.name),
      isOwner: post.is_owner,
      hasSubmitted: post.has_submitted
    })
  } catch (error) {
    console.error('Error fetching post:', error)
    res.status(500).json({ error: 'Failed to fetch post' })
  }
})

// Create new post
router.post('/', requireAuth, async (req: Request, res: Response) => {
  try {
    const {
      type,
      title,
      description,
      imageUrl,
      thumbnailUrl,
      userMarkedNsfw,
      location,
      address,
      userDrawing: rawDrawing,
      userCaption,
      challengeType,
      challengeDifficulty,
      expiresAt,
      tags
    } = req.body

    // Validate required fields
    if (!type || !imageUrl) {
      return res.status(400).json({ error: 'Missing required fields: type, imageUrl' })
    }

    // Older clients used "challenge" for a find whose physical kind was unspecified.
    const legacyChallenge = type === 'challenge'
    if (!legacyChallenge && type !== 'persistent' && type !== 'temporary') {
      return res.status(400).json({ error: 'Choose Persistent or Temporary for the discovery.' })
    }
    const isChallenge = legacyChallenge || req.body.isChallenge === true

    await requireOwnedMedia(imageUrl, req.userId!)
    if (thumbnailUrl != null) await requireOwnedMedia(thumbnailUrl, req.userId!)
    const userDrawing = await checkedDrawing(rawDrawing, req.userId!)
    const isNsfw = userMarkedNsfw === true
    const moderationScore = null

    // Build location point if provided
    let locationPoint = null
    if (location != null) {
      if (!Number.isFinite(location.lat) || Math.abs(location.lat) > 90 ||
          !Number.isFinite(location.lng) || Math.abs(location.lng) > 180) {
        return res.status(400).json({ error: 'Invalid location coordinates' })
      }
      locationPoint = `POINT(${location.lng} ${location.lat})`
    }

    const result = await transaction(async (client) => {
      // Insert post - build query dynamically based on whether location is provided
      const hasLocation = locationPoint !== null

      const postResult = await client.query<{ id: number }>(
        `INSERT INTO eidola.posts (
          user_id, type, title, description, image_url, thumbnail_url,
          is_nsfw, user_marked_nsfw, moderation_status, moderation_score,
          location, address, user_drawing, user_caption,
          is_challenge, challenge_type, challenge_difficulty, expires_at
        ) VALUES (
          $1, $2, $3, $4, $5, $6,
          $7, $8, $9, $10,
          ${hasLocation ? `ST_GeographyFromText($11)` : 'NULL'}, ${hasLocation ? '$12' : '$11'}, ${hasLocation ? '$13' : '$12'}, ${hasLocation ? '$14' : '$13'},
          ${hasLocation ? '$15' : '$14'}, ${hasLocation ? '$16' : '$15'}, ${hasLocation ? '$17' : '$16'}, ${hasLocation ? '$18' : '$17'}
        ) RETURNING id`,
        hasLocation
          ? [
              req.userId, type, title, description, imageUrl, thumbnailUrl,
              isNsfw, userMarkedNsfw || false, 'approved', JSON.stringify(moderationScore),
              locationPoint, address, JSON.stringify(userDrawing), userCaption,
              isChallenge, isChallenge ? challengeType : null, isChallenge ? challengeDifficulty : null, expiresAt
            ]
          : [
              req.userId, type, title, description, imageUrl, thumbnailUrl,
              isNsfw, userMarkedNsfw || false, 'approved', JSON.stringify(moderationScore),
              address, JSON.stringify(userDrawing), userCaption,
              isChallenge, isChallenge ? challengeType : null, isChallenge ? challengeDifficulty : null, expiresAt
            ]
      )

      const postId = postResult.rows[0].id

      // Add tags if provided
      if (tags && Array.isArray(tags) && tags.length > 0) {
        for (const tagName of tags) {
          // Get or create tag
          const tagResult = await client.query<{ id: number }>(
            `INSERT INTO eidola.tags (name) VALUES ($1)
             ON CONFLICT (name) DO UPDATE SET name = EXCLUDED.name
             RETURNING id`,
            [tagName.toLowerCase()]
          )
          const tagId = tagResult.rows[0].id

          // Link tag to post
          await client.query(
            'INSERT INTO eidola.post_tags (post_id, tag_id) VALUES ($1, $2) ON CONFLICT DO NOTHING',
            [postId, tagId]
          )
        }
      }

      return postId
    })

    res.status(201).json({ id: result })
  } catch (error) {
    if (mediaFailure(error, res)) return
    console.error('Error creating post:', error)
    res.status(500).json({ error: 'Failed to create post' })
  }
})

// Like/unlike post
router.post('/:id/like', requireAuth, async (req: Request, res: Response) => {
  try {
    const postId = parseInt(req.params.id as string)

    // Check if already liked
    const existing = await getOne<{ id: number }>(
      'SELECT id FROM eidola.likes WHERE post_id = $1 AND user_id = $2',
      [postId, req.userId]
    )

    if (existing) {
      // Unlike
      await query('DELETE FROM eidola.likes WHERE post_id = $1 AND user_id = $2', [postId, req.userId])
      await query('UPDATE eidola.posts SET likes_count = likes_count - 1 WHERE id = $1', [postId])
      res.json({ liked: false })
    } else {
      // Like
      await query('INSERT INTO eidola.likes (post_id, user_id) VALUES ($1, $2)', [postId, req.userId])
      await query('UPDATE eidola.posts SET likes_count = likes_count + 1 WHERE id = $1', [postId])

      // Notify post owner
      const post = await getOne<{ user_id: number }>('SELECT user_id FROM eidola.posts WHERE id = $1', [postId])
      if (post && post.user_id !== req.userId) {
        createNotification({
          userId: post.user_id,
          type: 'like',
          actorId: req.userId,
          postId,
          message: 'liked your post',
        })
      }

      res.json({ liked: true })
    }
  } catch (error) {
    console.error('Error toggling like:', error)
    res.status(500).json({ error: 'Failed to toggle like' })
  }
})

// Sus/unsus post (mark as suspected AI)
router.post('/:id/sus', requireAuth, async (req: Request, res: Response) => {
  try {
    const postId = parseInt(req.params.id as string)

    // Check if already sus'd
    const existing = await getOne<{ id: number }>(
      'SELECT id FROM eidola.sus WHERE post_id = $1 AND user_id = $2',
      [postId, req.userId]
    )

    // Check if user has voted real (can't vote both)
    const hasReal = await getOne<{ id: number }>(
      'SELECT id FROM eidola.real_votes WHERE post_id = $1 AND user_id = $2',
      [postId, req.userId]
    )

    // Check if user already earned points for voting on this post
    const alreadyEarnedPoints = await getOne<{ id: number }>(
      'SELECT id FROM eidola.vote_points_earned WHERE post_id = $1 AND user_id = $2',
      [postId, req.userId]
    )

    if (existing) {
      // Un-sus (no points change)
      await query('DELETE FROM eidola.sus WHERE post_id = $1 AND user_id = $2', [postId, req.userId])
      await query('UPDATE eidola.posts SET sus_count = sus_count - 1 WHERE id = $1', [postId])
      res.json({ sus: false, pointsEarned: 0 })
    } else {
      // If user had voted real, remove that first
      if (hasReal) {
        await query('DELETE FROM eidola.real_votes WHERE post_id = $1 AND user_id = $2', [postId, req.userId])
        await query('UPDATE eidola.posts SET real_count = real_count - 1 WHERE id = $1', [postId])
      }

      // Sus the post
      await query('INSERT INTO eidola.sus (post_id, user_id) VALUES ($1, $2)', [postId, req.userId])
      await query('UPDATE eidola.posts SET sus_count = sus_count + 1 WHERE id = $1', [postId])

      // Award points only if first time voting on this post
      let pointsEarned = 0
      if (!alreadyEarnedPoints) {
        await query('UPDATE eidola.users SET points = points + $1 WHERE id = $2', [POINTS.VOTE, req.userId])
        await query('INSERT INTO eidola.vote_points_earned (post_id, user_id) VALUES ($1, $2)', [postId, req.userId])
        pointsEarned = POINTS.VOTE
      }

      // Notify post owner that someone is suspicious
      const post = await getOne<{ user_id: number }>('SELECT user_id FROM eidola.posts WHERE id = $1', [postId])
      if (post && post.user_id !== req.userId) {
        createNotification({
          userId: post.user_id,
          type: 'sus',
          actorId: req.userId,
          postId,
          message: 'thinks your post might be AI 🤖',
        })
      }

      res.json({ sus: true, removedReal: !!hasReal, pointsEarned })
    }
  } catch (error) {
    console.error('Error toggling sus:', error)
    res.status(500).json({ error: 'Failed to toggle sus' })
  }
})

// Vote "real" on a post (I believe this is authentic)
router.post('/:id/real', requireAuth, async (req: Request, res: Response) => {
  try {
    const postId = parseInt(req.params.id as string)

    // Check if already voted real
    const existing = await getOne<{ id: number }>(
      'SELECT id FROM eidola.real_votes WHERE post_id = $1 AND user_id = $2',
      [postId, req.userId]
    )

    // Check if user has sus'd this post (can't vote both)
    const hasSus = await getOne<{ id: number }>(
      'SELECT id FROM eidola.sus WHERE post_id = $1 AND user_id = $2',
      [postId, req.userId]
    )

    // Check if user already earned points for voting on this post
    const alreadyEarnedPoints = await getOne<{ id: number }>(
      'SELECT id FROM eidola.vote_points_earned WHERE post_id = $1 AND user_id = $2',
      [postId, req.userId]
    )

    if (existing) {
      // Remove real vote (no points change)
      await query('DELETE FROM eidola.real_votes WHERE post_id = $1 AND user_id = $2', [postId, req.userId])
      await query('UPDATE eidola.posts SET real_count = real_count - 1 WHERE id = $1', [postId])
      res.json({ real: false, pointsEarned: 0 })
    } else {
      // If user had sus'd, remove that first
      if (hasSus) {
        await query('DELETE FROM eidola.sus WHERE post_id = $1 AND user_id = $2', [postId, req.userId])
        await query('UPDATE eidola.posts SET sus_count = sus_count - 1 WHERE id = $1', [postId])
      }

      // Add real vote
      await query('INSERT INTO eidola.real_votes (post_id, user_id) VALUES ($1, $2)', [postId, req.userId])
      await query('UPDATE eidola.posts SET real_count = real_count + 1 WHERE id = $1', [postId])

      // Award points only if first time voting on this post
      let pointsEarned = 0
      if (!alreadyEarnedPoints) {
        await query('UPDATE eidola.users SET points = points + $1 WHERE id = $2', [POINTS.VOTE, req.userId])
        await query('INSERT INTO eidola.vote_points_earned (post_id, user_id) VALUES ($1, $2)', [postId, req.userId])
        pointsEarned = POINTS.VOTE
      }

      res.json({ real: true, removedSus: !!hasSus, pointsEarned })
    }
  } catch (error) {
    console.error('Error toggling real vote:', error)
    res.status(500).json({ error: 'Failed to toggle real vote' })
  }
})

// Get potential confession points (for UI display)
router.get('/:id/confess-points', requireAuth, async (req: Request, res: Response) => {
  try {
    const postId = parseInt(req.params.id as string)
    
    const post = await getOne<{ user_id: number; is_busted: boolean; sus_count: number; real_count: number }>(
      'SELECT user_id, is_busted, sus_count, real_count FROM eidola.posts WHERE id = $1',
      [postId]
    )

    if (!post) {
      return res.status(404).json({ error: 'Post not found' })
    }

    if (post.user_id !== req.userId) {
      return res.status(403).json({ error: 'Not your post' })
    }

    if (post.is_busted) {
      return res.json({ points: 0, alreadyConfessed: true })
    }

    const points = calculateConfessionPoints(post.real_count, post.sus_count)
    res.json({ 
      points, 
      realCount: post.real_count, 
      susCount: post.sus_count,
      isTrusted: post.real_count > post.sus_count
    })
  } catch (error) {
    console.error('Error getting confess points:', error)
    res.status(500).json({ error: 'Failed to get confess points' })
  }
})

// Confess to AI usage (owner only)
router.post('/:id/confess', requireAuth, async (req: Request, res: Response) => {
  try {
    const postId = parseInt(req.params.id as string)

    // Verify ownership
    const post = await getOne<{ user_id: number; is_busted: boolean }>(
      'SELECT user_id, is_busted FROM eidola.posts WHERE id = $1',
      [postId]
    )

    if (!post) {
      return res.status(404).json({ error: 'Post not found' })
    }

    if (post.user_id !== req.userId) {
      return res.status(403).json({ error: 'Only the post owner can confess' })
    }

    if (post.is_busted) {
      return res.status(400).json({ error: 'Already confessed' })
    }

    // Get vote counts to calculate bonus
    const postData = await getOne<{ sus_count: number; real_count: number }>(
      'SELECT sus_count, real_count FROM eidola.posts WHERE id = $1',
      [postId]
    )
    
    const susCount = postData?.sus_count || 0
    const realCount = postData?.real_count || 0
    
    // Calculate points using config
    const pointsEarned = calculateConfessionPoints(realCount, susCount)

    // Mark as busted + award points
    await query('UPDATE eidola.posts SET is_busted = true WHERE id = $1', [postId])
    await query('UPDATE eidola.users SET points = points + $1 WHERE id = $2', [pointsEarned, req.userId])

    res.json({ busted: true, pointsEarned })
  } catch (error) {
    console.error('Error confessing:', error)
    res.status(500).json({ error: 'Failed to confess' })
  }
})

// Get comments for a post
router.get('/:id/comments', optionalAuth, async (req: Request, res: Response) => {
  try {
    const postId = parseInt(req.params.id as string)

    // Exclude comments from test users
    const comments = await getMany<{
      id: number
      content: string
      created_at: string
      likes_count: number
      is_liked: boolean
      username: string
      display_name: string | null
      avatar_url: string | null
    }>(
      `SELECT c.id, c.content, c.created_at,
              COALESCE(c.likes_count, 0) as likes_count,
              ${req.userId ? 'EXISTS(SELECT 1 FROM eidola.comment_likes WHERE comment_id = c.id AND user_id = $2) as is_liked' : 'false as is_liked'},
              u.username, u.display_name, u.avatar_url
       FROM eidola.comments c
       JOIN eidola.users u ON c.user_id = u.id
       WHERE c.post_id = $1
         AND COALESCE(u.is_test_user, false) = false
       ORDER BY c.created_at ASC`,
      req.userId ? [postId, req.userId] : [postId]
    )

    res.json(comments.map(c => ({
      id: c.id,
      content: c.content,
      createdAt: c.created_at,
      likesCount: c.likes_count,
      isLiked: c.is_liked,
      user: {
        username: c.username,
        displayName: c.display_name,
        avatarUrl: c.avatar_url
      }
    })))
  } catch (error) {
    console.error('Error fetching comments:', error)
    res.status(500).json({ error: 'Failed to fetch comments' })
  }
})

// Add comment to post
router.post('/:id/comments', requireAuth, async (req: Request, res: Response) => {
  try {
    const postId = parseInt(req.params.id as string)
    const { content } = req.body

    if (!content?.trim()) {
      return res.status(400).json({ error: 'Comment content required' })
    }

    const result = await query<{ id: number }>(
      'INSERT INTO eidola.comments (post_id, user_id, content) VALUES ($1, $2, $3) RETURNING id',
      [postId, req.userId, content.trim()]
    )

    // Update comment count
    await query('UPDATE eidola.posts SET comments_count = comments_count + 1 WHERE id = $1', [postId])

    // Notify post owner
    const post = await getOne<{ user_id: number }>('SELECT user_id FROM eidola.posts WHERE id = $1', [postId])
    if (post && post.user_id !== req.userId) {
      createNotification({
        userId: post.user_id,
        type: 'comment',
        actorId: req.userId,
        postId,
        message: 'commented on your post',
      })
    }

    res.status(201).json({ id: result.rows[0].id })
  } catch (error) {
    console.error('Error adding comment:', error)
    res.status(500).json({ error: 'Failed to add comment' })
  }
})

// Like/unlike a comment
router.post('/:id/comments/:commentId/like', requireAuth, async (req: Request, res: Response) => {
  try {
    const postId = parseInt(req.params.id as string)
    const commentId = parseInt(req.params.commentId as string)

    // Verify comment exists and belongs to the post
    const comment = await getOne<{ id: number; user_id: number }>(
      'SELECT id, user_id FROM eidola.comments WHERE id = $1 AND post_id = $2',
      [commentId, postId]
    )

    if (!comment) {
      return res.status(404).json({ error: 'Comment not found' })
    }

    // Check if already liked
    const existing = await getOne<{ id: number }>(
      'SELECT id FROM eidola.comment_likes WHERE comment_id = $1 AND user_id = $2',
      [commentId, req.userId]
    )

    if (existing) {
      // Unlike
      await query('DELETE FROM eidola.comment_likes WHERE comment_id = $1 AND user_id = $2', [commentId, req.userId])
      await query('UPDATE eidola.comments SET likes_count = likes_count - 1 WHERE id = $1', [commentId])
      res.json({ liked: false })
    } else {
      // Like
      await query('INSERT INTO eidola.comment_likes (comment_id, user_id) VALUES ($1, $2)', [commentId, req.userId])
      await query('UPDATE eidola.comments SET likes_count = likes_count + 1 WHERE id = $1', [commentId])

      // Notify comment author
      if (comment.user_id !== req.userId) {
        createNotification({
          userId: comment.user_id,
          type: 'comment_like',
          actorId: req.userId,
          postId,
          message: 'liked your comment',
        })
      }

      res.json({ liked: true })
    }
  } catch (error) {
    console.error('Error toggling comment like:', error)
    res.status(500).json({ error: 'Failed to toggle comment like' })
  }
})

// Delete post (owner only)
router.delete('/:id', requireAuth, async (req: Request, res: Response) => {
  try {
    const postId = parseInt(req.params.id as string)

    // Verify ownership
    const post = await getOne<{ user_id: number }>('SELECT user_id FROM eidola.posts WHERE id = $1', [postId])

    if (!post) {
      return res.status(404).json({ error: 'Post not found' })
    }

    if (post.user_id !== req.userId) {
      return res.status(403).json({ error: 'Not authorized to delete this post' })
    }

    await query('DELETE FROM eidola.posts WHERE id = $1', [postId])

    res.json({ success: true })
  } catch (error) {
    console.error('Error deleting post:', error)
    res.status(500).json({ error: 'Failed to delete post' })
  }
})

// Report a post
router.post('/:id/report', requireAuth, async (req: Request, res: Response) => {
  try {
    const postId = parseInt(req.params.id as string)
    const { reason, description } = req.body

    if (!reason || !['spam', 'nsfw', 'harassment', 'copyright', 'other'].includes(reason)) {
      return res.status(400).json({ error: 'Invalid or missing reason. Must be: spam, nsfw, harassment, copyright, or other' })
    }

    // Check if post exists
    const post = await getOne<{ id: number }>('SELECT id FROM eidola.posts WHERE id = $1', [postId])
    if (!post) {
      return res.status(404).json({ error: 'Post not found' })
    }

    // Check if user already reported this post
    const existingReport = await getOne<{ id: number }>(
      'SELECT id FROM eidola.reports WHERE post_id = $1 AND reporter_id = $2',
      [postId, req.userId]
    )
    if (existingReport) {
      return res.status(400).json({ error: 'You have already reported this post' })
    }

    // Create report
    await query(
      'INSERT INTO eidola.reports (post_id, reporter_id, reason, description) VALUES ($1, $2, $3, $4)',
      [postId, req.userId, reason, description || null]
    )

    res.json({ success: true, message: 'Report submitted successfully' })
  } catch (error) {
    console.error('Error reporting post:', error)
    res.status(500).json({ error: 'Failed to submit report' })
  }
})

// Helper to format post for API response
function formatPost(post: PostRow) {
  return {
    id: post.id,
    userId: post.user_id,
    type: post.type,
    title: post.title,
    description: post.description,
    imageUrl: post.image_url,
    thumbnailUrl: post.thumbnail_url,
    isNsfw: post.is_nsfw,
    userMarkedNsfw: post.user_marked_nsfw,
    moderationStatus: post.moderation_status,
    moderationScore: post.moderation_score,
    location: post.latitude != null && post.longitude != null ? { lat: post.latitude, lng: post.longitude } : null,
    address: post.address,
    userDrawing: post.user_drawing,
    userCaption: post.user_caption,
    isChallenge: post.is_challenge,
    challengeType: post.challenge_type,
    challengeDifficulty: post.challenge_difficulty,
    chainParentId: post.chain_parent_id,
    likesCount: post.likes_count,
    commentsCount: post.comments_count,
    checkinsCount: post.checkins_count,
    submissionsCount: post.submissions_count,
    susCount: post.sus_count,
    realCount: post.real_count,
    isBusted: post.is_busted,
    expiresAt: post.expires_at,
    createdAt: post.created_at,
    updatedAt: post.updated_at,
    user: {
      username: post.username,
      displayName: post.display_name,
      avatarUrl: post.avatar_url
    },
    isLiked: post.is_liked,
    isSus: post.is_sus,
    isReal: post.is_real
  }
}

export default router
