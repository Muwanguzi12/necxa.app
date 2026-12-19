import { MongoClient, ObjectId } from "npm:mongodb@6.12.0"
import type { Db } from "npm:mongodb@6.12.0"

export type EngagementEntityType = "post" | "product"

export type LegacyLike = {
  entityType: EngagementEntityType
  entityId: string
  userId: string
  createdAt?: string
}

export type LegacyComment = {
  entityType: EngagementEntityType
  entityId: string
  userId: string
  text: string
  sourceId: string
  createdAt?: string
}

type EntitySummary = {
  likes: number
  comments: number
  views: number
  likedByUser: boolean
}

let databasePromise: Promise<Db> | null = null

async function engagementDb(): Promise<Db> {
  if (databasePromise) return databasePromise
  const uri = Deno.env.get("MONGO_URI")?.trim()
  if (!uri) throw new Error("MONGO_URI is not configured")

  databasePromise = (async () => {
    const client = new MongoClient(uri, {
      appName: "necxa-edge-engagement",
      family: 4,
      connectTimeoutMS: 5_000,
      serverSelectionTimeoutMS: 5_000,
      maxPoolSize: 8,
      retryReads: true,
      retryWrites: true,
    })
    await client.connect()
    const db = client.db(
      Deno.env.get("MONGO_ENGAGEMENT_DB") || "necxa_engagement",
    )
    await Promise.all([
      db.collection("engagement_likes").createIndex(
        { entityType: 1, entityId: 1, userId: 1 },
        { unique: true, name: "unique_entity_like" },
      ),
      db.collection("engagement_comments").createIndex(
        { entityType: 1, entityId: 1, createdAt: -1 },
        { name: "entity_comments_recent" },
      ),
      db.collection("engagement_comments").createIndex(
        { entityType: 1, entityId: 1, userId: 1, idempotencyKey: 1 },
        {
          unique: true,
          name: "unique_entity_comment_request",
          partialFilterExpression: { idempotencyKey: { $type: "string" } },
        },
      ),
      db.collection("engagement_comments").createIndex(
        { sourceId: 1 },
        {
          unique: true,
          name: "unique_legacy_comment_source",
          partialFilterExpression: { sourceId: { $type: "string" } },
        },
      ),
      db.collection("engagement_totals").createIndex(
        { entityType: 1, entityId: 1 },
        { unique: true, name: "unique_entity_totals" },
      ),
      db.collection("engagement_comments").createIndex(
        { entityType: 1, entityId: 1, isPinned: -1, createdAt: -1 },
        { name: "entity_comments_pinned_recent" },
      ),
      db.collection("engagement_comment_likes").createIndex(
        { commentId: 1, userId: 1 },
        { unique: true, name: "unique_comment_like" },
      ),
      db.collection("engagement_migrations").createIndex(
        { key: 1 },
        { unique: true, name: "unique_engagement_migration" },
      ),
    ])
    return db
  })().catch((error) => {
    databasePromise = null
    throw error
  })

  return databasePromise
}

async function syncTotals(
  db: Db,
  entityType: EngagementEntityType,
  entityId: string,
) {
  const [likes, comments] = await Promise.all([
    db.collection("engagement_likes").countDocuments({ entityType, entityId }),
    db.collection("engagement_comments").countDocuments({
      entityType,
      entityId,
    }),
  ])
  await db.collection("engagement_totals").updateOne(
    { entityType, entityId },
    {
      $set: {
        entityType,
        entityId,
        likes,
        comments,
        updatedAt: new Date(),
      },
      $setOnInsert: { views: 0, createdAt: new Date() },
    },
    { upsert: true },
  )
  return { likes, comments }
}

export async function toggleEntityLike(input: {
  entityType: EngagementEntityType
  entityId: string
  userId: string
}) {
  const db = await engagementDb()
  const filter = {
    entityType: input.entityType,
    entityId: input.entityId,
    userId: input.userId,
  }
  const existing = await db.collection("engagement_likes").findOne(filter, {
    projection: { _id: 1 },
  })

  let liked: boolean
  if (existing) {
    await db.collection("engagement_likes").deleteOne(filter)
    liked = false
  } else {
    const result = await db.collection("engagement_likes").updateOne(
      filter,
      { $setOnInsert: { ...filter, createdAt: new Date() } },
      { upsert: true },
    )
    liked = result.upsertedCount > 0 || result.matchedCount > 0
  }

  const totals = await syncTotals(db, input.entityType, input.entityId)
  return { liked, likes: totals.likes }
}

function buildCommentLookupFilter(commentId: string) {
  return ObjectId.isValid(commentId)
    ? { _id: new ObjectId(commentId) }
    : { sourceId: commentId }
}

export async function createEntityComment(input: {
  entityType: EngagementEntityType
  entityId: string
  userId: string
  text: string
  idempotencyKey?: string
  parentId?: string
  replyToUserId?: string
  replyToUserName?: string
  giftBadge?: Record<string, unknown>
}) {
  const db = await engagementDb()
  const filter = input.idempotencyKey
    ? {
      entityType: input.entityType,
      entityId: input.entityId,
      userId: input.userId,
      idempotencyKey: input.idempotencyKey,
    }
    : null

  if (filter) {
    const existing = await db.collection("engagement_comments").findOne(filter)
    if (existing) {
      const totals = await syncTotals(db, input.entityType, input.entityId)
      return {
        id: existing._id.toString(),
        entityType: existing.entityType,
        entityId: existing.entityId,
        userId: existing.userId,
        text: existing.text,
        parentId: existing.parentId ?? null,
        replyToUserId: existing.replyToUserId ?? null,
        replyToUserName: existing.replyToUserName ?? null,
        giftBadge: existing.giftBadge ?? null,
        likesCount: Number(existing.likesCount ?? 0),
        creatorLiked: existing.creatorLiked === true,
        isPinned: existing.isPinned === true,
        viewerHasLiked: false,
        createdAt: existing.createdAt,
        commentsCount: totals.comments,
      }
    }
  }

  // Enforce 1-level-deep nesting: if replying to a reply, attach to its parent.
  let resolvedParentId = input.parentId?.trim() || null
  if (resolvedParentId) {
    const parentDoc = await db.collection("engagement_comments").findOne(
      buildCommentLookupFilter(resolvedParentId),
      { projection: { parentId: 1 } },
    )
    if (parentDoc?.parentId && typeof parentDoc.parentId === "string") {
      resolvedParentId = parentDoc.parentId
    }
  }

  const document = {
    entityType: input.entityType,
    entityId: input.entityId,
    userId: input.userId,
    text: input.text,
    ...(resolvedParentId ? { parentId: resolvedParentId } : {}),
    ...(input.replyToUserId ? { replyToUserId: input.replyToUserId } : {}),
    ...(input.replyToUserName ? { replyToUserName: input.replyToUserName } : {}),
    ...(input.giftBadge ? { giftBadge: input.giftBadge } : {}),
    likesCount: 0,
    creatorLiked: false,
    isPinned: false,
    ...(input.idempotencyKey
      ? { idempotencyKey: input.idempotencyKey }
      : {}),
    createdAt: new Date(),
  }
  const result = await db.collection("engagement_comments").insertOne(document)
  const totals = await syncTotals(db, input.entityType, input.entityId)
  return {
    id: result.insertedId.toString(),
    ...document,
    viewerHasLiked: false,
    commentsCount: totals.comments,
  }
}

export async function listEntityComments(input: {
  entityType: EngagementEntityType
  entityId: string
  limit?: number
  viewerUserId?: string
  creatorUserId?: string
}) {
  const db = await engagementDb()
  const comments = await db.collection("engagement_comments")
    .find(
      { entityType: input.entityType, entityId: input.entityId },
      { projection: { idempotencyKey: 0 } },
    )
    .sort({ isPinned: -1, createdAt: -1 })
    .limit(Math.min(Math.max(input.limit ?? 100, 1), 200))
    .toArray()

  const commentIds = comments.map((c) => c._id.toString())
  const viewerLikedIds = new Set<string>()
  const creatorLikedIds = new Set<string>()

  if (commentIds.length > 0 && (input.viewerUserId || input.creatorUserId)) {
    const targetUsers = [
      ...new Set(
        [input.viewerUserId, input.creatorUserId].filter(Boolean) as string[],
      ),
    ]
    const likeDocs = await db.collection("engagement_comment_likes")
      .find(
        {
          commentId: { $in: commentIds },
          userId: { $in: targetUsers },
        },
        { projection: { _id: 0, commentId: 1, userId: 1 } },
      )
      .toArray()

    for (const doc of likeDocs) {
      if (input.viewerUserId && doc.userId === input.viewerUserId) {
        viewerLikedIds.add(String(doc.commentId))
      }
      if (input.creatorUserId && doc.userId === input.creatorUserId) {
        creatorLikedIds.add(String(doc.commentId))
      }
    }
  }

  return comments.map(({ _id, ...comment }) => {
    const id = _id.toString()
    return {
      id,
      ...comment,
      likesCount: Number(comment.likesCount ?? 0),
      viewerHasLiked: viewerLikedIds.has(id),
      creatorLiked: comment.creatorLiked === true || creatorLikedIds.has(id),
      isPinned: comment.isPinned === true,
    }
  })
}

export async function toggleEntityCommentLike(input: {
  commentId: string
  userId: string
  entityOwnerId?: string | null
}) {
  const db = await engagementDb()
  const lookup = buildCommentLookupFilter(input.commentId)
  const commentDoc = await db.collection("engagement_comments").findOne(lookup)
  if (!commentDoc) {
    return null
  }
  const canonicalId = commentDoc._id.toString()
  const filter = { commentId: canonicalId, userId: input.userId }
  const existing = await db.collection("engagement_comment_likes").findOne(
    filter,
    { projection: { _id: 1 } },
  )

  let liked = false
  if (existing) {
    await db.collection("engagement_comment_likes").deleteOne(filter)
    liked = false
  } else {
    const res = await db.collection("engagement_comment_likes").updateOne(
      filter,
      {
        $setOnInsert: {
          commentId: canonicalId,
          entityType: commentDoc.entityType,
          entityId: commentDoc.entityId,
          userId: input.userId,
          createdAt: new Date(),
        },
      },
      { upsert: true },
    )
    liked = res.upsertedCount > 0 || res.matchedCount > 0
  }

  const likesCount = await db.collection("engagement_comment_likes")
    .countDocuments({ commentId: canonicalId })

  let creatorLiked = commentDoc.creatorLiked === true
  if (input.entityOwnerId) {
    if (input.userId === input.entityOwnerId) {
      creatorLiked = liked
    } else {
      const ownerLike = await db.collection("engagement_comment_likes").findOne(
        { commentId: canonicalId, userId: input.entityOwnerId },
        { projection: { _id: 1 } },
      )
      creatorLiked = ownerLike != null
    }
  }

  await db.collection("engagement_comments").updateOne(
    { _id: commentDoc._id },
    { $set: { likesCount, creatorLiked } },
  )

  return {
    id: canonicalId,
    liked,
    likesCount,
    creatorLiked,
  }
}

export async function pinEntityComment(input: {
  entityType: EngagementEntityType
  entityId: string
  commentId: string
  pinned: boolean
}) {
  const db = await engagementDb()
  const lookup = buildCommentLookupFilter(input.commentId)
  const target = await db.collection("engagement_comments").findOne({
    ...lookup,
    entityType: input.entityType,
    entityId: input.entityId,
  })
  if (!target) return null
  if (target.parentId) {
    throw new Error("Only top-level comments can be pinned")
  }

  if (input.pinned) {
    await db.collection("engagement_comments").updateMany(
      { entityType: input.entityType, entityId: input.entityId, isPinned: true },
      { $set: { isPinned: false } },
    )
  }

  await db.collection("engagement_comments").updateOne(
    { _id: target._id },
    { $set: { isPinned: input.pinned } },
  )

  return { id: target._id.toString(), isPinned: input.pinned }
}

export async function deleteEntityComment(input: {
  entityType: EngagementEntityType
  entityId: string
  commentId: string
  actorUserId: string
  entityOwnerId?: string | null
}) {
  const db = await engagementDb()
  const lookup = buildCommentLookupFilter(input.commentId)
  const target = await db.collection("engagement_comments").findOne({
    ...lookup,
    entityType: input.entityType,
    entityId: input.entityId,
  })
  if (!target) return { notFound: true as const }

  const isCommentAuthor = target.userId === input.actorUserId
  const isEntityOwner =
    Boolean(input.entityOwnerId) && target && input.entityOwnerId === input.actorUserId
  if (!isCommentAuthor && !isEntityOwner) {
    return { forbidden: true as const }
  }

  const canonicalId = target._id.toString()
  const children = await db.collection("engagement_comments")
    .find(
      {
        entityType: input.entityType,
        entityId: input.entityId,
        parentId: canonicalId,
      },
      { projection: { _id: 1 } },
    )
    .toArray()
  const idsToClean = [canonicalId, ...children.map((c) => c._id.toString())]

  await db.collection("engagement_comments").deleteMany({
    entityType: input.entityType,
    entityId: input.entityId,
    $or: [{ _id: target._id }, { parentId: canonicalId }],
  })
  await db.collection("engagement_comment_likes").deleteMany({
    commentId: { $in: idsToClean },
  })

  const totals = await syncTotals(db, input.entityType, input.entityId)
  return {
    deleted: true as const,
    deletedId: canonicalId,
    commentsCount: totals.comments,
  }
}

export async function getEntitySummaries(input: {
  entityType: EngagementEntityType
  entityIds: string[]
  userId?: string
}) {
  const ids = [...new Set(input.entityIds.filter(Boolean))]
  const summaries = new Map<string, EntitySummary>()
  if (ids.length === 0) return summaries

  const db = await engagementDb()
  const [totals, likes] = await Promise.all([
    db.collection("engagement_totals")
      .find(
        { entityType: input.entityType, entityId: { $in: ids } },
        { projection: { _id: 0, entityId: 1, likes: 1, comments: 1, views: 1 } },
      )
      .toArray(),
    input.userId
      ? db.collection("engagement_likes")
        .find(
          {
            entityType: input.entityType,
            entityId: { $in: ids },
            userId: input.userId,
          },
          { projection: { _id: 0, entityId: 1 } },
        )
        .toArray()
      : [],
  ])
  const likedIds = new Set(likes.map((like) => String(like.entityId)))
  for (const id of ids) {
    const total = totals.find((entry) => String(entry.entityId) === id)
    summaries.set(id, {
      likes: Number(total?.likes || 0),
      comments: Number(total?.comments || 0),
      views: Number(total?.views || 0),
      likedByUser: likedIds.has(id),
    })
  }
  return summaries
}

export async function deleteEntityEngagement(input: {
  entityType: EngagementEntityType
  entityId: string
}) {
  const db = await engagementDb()
  await Promise.all([
    db.collection("engagement_likes").deleteMany(input),
    db.collection("engagement_comments").deleteMany(input),
    db.collection("engagement_totals").deleteOne(input),
  ])
}

export async function importLegacyEngagement(input: {
  likes: LegacyLike[]
  comments: LegacyComment[]
}) {
  const db = await engagementDb()
  if (input.likes.length > 0) {
    await db.collection("engagement_likes").bulkWrite(
      input.likes.map((like) => ({
        updateOne: {
          filter: {
            entityType: like.entityType,
            entityId: like.entityId,
            userId: like.userId,
          },
          update: {
            $setOnInsert: {
              entityType: like.entityType,
              entityId: like.entityId,
              userId: like.userId,
              createdAt: like.createdAt
                ? new Date(like.createdAt)
                : new Date(),
            },
          },
          upsert: true,
        },
      })),
      { ordered: false },
    )
  }

  if (input.comments.length > 0) {
    await db.collection("engagement_comments").bulkWrite(
      input.comments.map((comment) => ({
        updateOne: {
          filter: { sourceId: comment.sourceId },
          update: {
            $setOnInsert: {
              entityType: comment.entityType,
              entityId: comment.entityId,
              userId: comment.userId,
              text: comment.text,
              sourceId: comment.sourceId,
              createdAt: comment.createdAt
                ? new Date(comment.createdAt)
                : new Date(),
            },
          },
          upsert: true,
        },
      })),
      { ordered: false },
    )
  }

  const affected = new Map<string, {
    entityType: EngagementEntityType
    entityId: string
  }>()
  for (const item of [...input.likes, ...input.comments]) {
    affected.set(`${item.entityType}:${item.entityId}`, {
      entityType: item.entityType,
      entityId: item.entityId,
    })
  }
  for (const entity of affected.values()) {
    await syncTotals(db, entity.entityType, entity.entityId)
  }

  await db.collection("engagement_migrations").updateOne(
    { key: "supabase-community-v1" },
    {
      $set: {
        key: "supabase-community-v1",
        likesProcessed: input.likes.length,
        commentsProcessed: input.comments.length,
        completedAt: new Date(),
      },
    },
    { upsert: true },
  )
  return {
    likesProcessed: input.likes.length,
    commentsProcessed: input.comments.length,
    entitiesRecounted: affected.size,
  }
}
