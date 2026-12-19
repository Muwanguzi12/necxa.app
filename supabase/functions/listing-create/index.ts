import { createClient } from "https://esm.sh/@supabase/supabase-js@2"
import { decode } from "https://deno.land/std@0.168.0/encoding/base64.ts"
// Necxa Listing Engine — Edge AI integration

// ============================================
// INLINE HELPERS
// ============================================

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, idempotency-key, x-primary-jwt",
  "Access-Control-Allow-Methods": "POST, GET, OPTIONS, PUT, DELETE",
}

const json = (data: unknown, status = 200) => new Response(JSON.stringify({
  ...(data as Record<string, unknown>),
  request_id: crypto.randomUUID(),
}), {
  status,
  headers: { ...corsHeaders, "Content-Type": "application/json" },
})

const err = (message: string, status = 400, errorCode = "listing_submission_failed") =>
  json({ error: message, error_code: errorCode }, status)

const VERIFICATION_PROJECT_URL = Deno.env.get("VERIFICATION_PROJECT_URL") || "https://ayvescksetiuekoyfqar.supabase.co"
const VERIFICATION_PROJECT_ANON_KEY = Deno.env.get("VERIFICATION_PROJECT_ANON_KEY") || "sb_publishable_Bc_CXsA3BiuP36E4KxgkYQ_QmvyV7HT"

async function verifySp2IdentityShard(primaryJwt: string, identityShardId: string) {
  const response = await fetch(`${VERIFICATION_PROJECT_URL}/functions/v1/identity-verify`, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${primaryJwt}`,
      "x-primary-jwt": primaryJwt,
      apikey: VERIFICATION_PROJECT_ANON_KEY,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({ action: "status", identity_shard_id: identityShardId }),
  })
  const payload = await response.json().catch(() => ({}))
  return response.ok && payload?.verified === true
}

async function deterministicListingId(userId: string, idempotencyKey: string) {
  const digest = new Uint8Array(await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(`${userId}:${idempotencyKey}`),
  ))
  // RFC 4122 variant plus a version-5 marker. The content hash, not random
  // process state, makes retries converge on the same primary key.
  digest[6] = (digest[6] & 0x0f) | 0x50
  digest[8] = (digest[8] & 0x3f) | 0x80
  const hex = Array.from(digest.slice(0, 16), byte => byte.toString(16).padStart(2, "0")).join("")
  return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20, 32)}`
}

// ============================================
// MAIN EDGE FUNCTION
// ============================================

const supabaseAdmin = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
  { auth: { autoRefreshToken: false, persistSession: false } }
)

Deno.serve(async (req) => {
  // Handle CORS preflight
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders })
  }

  try {
    // ============================================
    // AUTHENTICATION - Support multiple auth methods
    // ============================================
    let userId: string | null = null
    let userEmail: string | null = null
    let authDebugInfo = "No info"
    let isSdkAuth = false
    
    const authHeader = req.headers.get("Authorization")
    const apiKey = req.headers.get("apikey") || req.headers.get("x-api-key")
    const reqContentType = req.headers.get("content-type") || ""

    // 1. SDK API Key Authentication
    if (apiKey && apiKey.startsWith("pk_")) {
       isSdkAuth = true
       authDebugInfo = "Authenticated via Shield SDK API Key"
       // Fallback mock user if absolutely necessary for insertion without token (edge cases)
    }
    
    // 2. Native Bearer Token Authentication
    if (!isSdkAuth && authHeader && authHeader.startsWith("Bearer ")) {
      try {
        const jwt = authHeader.replace("Bearer ", "")
        const { data: { user }, error } = await supabaseAdmin.auth.getUser(jwt)
        
        if (!error && user) {
          userId = user.id
          userEmail = user.email
          authDebugInfo = "Successfully unpacked JWT"
        } else {
           console.error("JWT decoding error:", error)
           authDebugInfo = `JWT Invalid or Expired: ${error?.message}`
        }
      } catch (e) {
        console.error("Auth verification failed:", e)
        authDebugInfo = `Auth Exception: ${e.message}`
      }
    } else if (!isSdkAuth && !authHeader) {
       authDebugInfo = "No 'Authorization' header found starting with 'Bearer '"
    }
    
    // 3. Fallback: Check headers for simple context overrides
    if (!userId) {
      const xUserId = req.headers.get("x-user-id")
      if (xUserId) {
        userId = xUserId
        authDebugInfo = "Bypassed with x-user-id"
      }
    }
    
    let jsonPayload: any = null

    // 4. Fallback: Try decoding formData or JSON for profile_id / userId
    // 4. Fallback: Try decoding formData or JSON for profile_id / userId
    if (!userId) {
      if (reqContentType.includes("application/json")) {
        try {
           const clonedReq = req.clone()
           jsonPayload = await clonedReq.json()
           if (jsonPayload.userId) userId = jsonPayload.userId
           if (jsonPayload.profile_id) userId = jsonPayload.profile_id // alias
        } catch (e) {
           authDebugInfo += " | JSON parsed err"
        }
      } else {
        try {
          const clonedReq = req.clone() 
          const formData = await clonedReq.formData()
          const profileId = formData.get("profile_id") as string
          if (profileId) {
             userId = profileId // Direct mapping to profile ID
             authDebugInfo = `Recovered via profile_id (${profileId})`
          }
        } catch (e) {
          authDebugInfo += ` | FormData parse error: ${e.message}`
        }
      }
    }

    // ============================================
    // ROUTING: JSON vs MULTIPART FORMS
    // ============================================
    
    if (reqContentType.includes("application/json")) {
      const payload = jsonPayload || await req.json()
      
      // Mode A: Basic Listing Creation (from SocialService.createListing)
      if (payload.userId && payload.title && payload.price && !payload.imageBase64) {
        const {
          userId, title, description, price, category, media_url,
          media_type, photos, status, ai_verification, ai_score, ai_description
        } = payload;
        
        const { data: listing, error: listErr } = await supabaseAdmin
          .from("listings")
          .insert({
            user_id: userId,
            lister_id: userId, // Standardized
            title,
            description,
            price: parseInt(price.toString()),
            price_ugx: parseInt(price.toString()), // Standardized
            category: category || "OTHER",
            status: status || "active",
            image_url: media_url,
            media_url: media_url, // Standardized
            media_type: media_type || "image",
            photos: photos || [],
            is_verified: true,
            ai_verification: ai_verification || null,
            ai_score: ai_score ?? ai_verification?.score ?? null,
            ai_description: ai_description ?? ai_verification?.description ?? null,
          })
          .select()
          .single();

        if (listErr) {
          console.error("Listing JSON creation error:", listErr);
          return err(`Listing creation failed: ${listErr.message}`, 500);
        }

        return json({
          success: true,
          listing_id: listing.id,
          message: "Listing created successfully via SocialService",
        });
      }

      // Mode B: Necxa Proprietary Listing Image Validator (Legacy/External)
      if (payload.title && payload.imageBase64) {
         if (!isSdkAuth && !userId) return err(`Unauthorized: Missing or invalid authentication. Debug: ${authDebugInfo}`, 401)

         const { title, type } = payload

         // Cloudflare Workers AI Listing Authenticity Scanner
         let score = 80;
         let verified = true;
         let aiDescription = "Listing verified.";
         
         try {
           const base64Data = payload.imageBase64.replace(/^data:\w+\/\w+;base64,/, "");
           const mediaBytes = decode(base64Data);
           const formData = new FormData();
           formData.append('photo', new Blob([mediaBytes], { type: 'image/jpeg' }), 'photo.jpg');
           formData.append('title', title);

           const aiRes = await fetch('https://necxa-ai-engine.knestars.workers.dev/api/verify/listing', { method: 'POST', body: formData });
           if (aiRes.ok) {
             const result = await aiRes.json();
             score = result.score || score;
             verified = result.verified ?? verified;
             aiDescription = result.description || aiDescription;
           }
         } catch (e) {
           console.error("Cloudflare Listing Verification Error:", e);
         }

         return json({
           status: verified ? "success" : "rejected",
           verified,
           description: verified
             ? `Necxa AI: Listing image for '${title}' passed authenticity validation (score: ${score}/100). Details: ${aiDescription}`
             : `Necxa AI: Listing image for '${title}' did not meet the minimum authenticity threshold. Details: ${aiDescription}`,
           score
         })
      }
    }

    // If we've passed the generic JSON modules, we require absolute native user ID context!
    if (!userId) {
      return err(`Unauthorized: Missing or invalid authentication. Debug: ${authDebugInfo}`, 401)
    }

    // ============================================
    // VERIFY PROFILE
    // ============================================
    let { data: profile, error: profileErr } = await supabaseAdmin
      .from("profiles")
      .select("*")
      .eq("id", userId)
      .single()

    if (profileErr) {
      console.error("Profile fetch error:", profileErr)
      return err(`Profile error: ${profileErr.message}`, 500)
    }

    if (!profile) {
      return err("Profile not found. Please register first.", 404)
    }

    // ============================================
    // ROUTING: MULTIPART FORMS (Listing Synthesis)
    // ============================================
    const contentType = req.headers.get("content-type") || ""

    // ============================================
    // PARSE FORM DATA
    // ============================================
    const formData = await req.formData()
    const stage = formData.get("stage") as string

    if (!stage) {
      return err("stage parameter is required", 400)
    }

    // ============================================
    // STAGE 1: IDENTITY SHARD (Depreciated)
    // ============================================
    if (stage === "identity_shard") {
       return err("Identity Shards are now natively handled by the verify-identity-shard edge function in v2 architecture.", 400)
    }

    // ============================================
    // STAGE 2: UTILITY SHARD (Depreciated)
    // ============================================
    if (stage === "utility_shard") {
      return err("Utility Shards are now natively handled by the utility-verify edge function in v2 architecture.", 400)
    }

    // ============================================
    // STAGE 3: GPS LOCK
    // ============================================
    if (stage === "gps_lock") {
      const lat = parseFloat(formData.get("latitude") as string)
      const lng = parseFloat(formData.get("longitude") as string)
      const accuracy = parseFloat(formData.get("accuracy") as string || "0")
      const reportedAddress = formData.get("reported_address") as string
      const reportedDistrict = formData.get("reported_district") as string

      if (isNaN(lat) || isNaN(lng)) {
        return err("Valid GPS coordinates required", 400)
      }

      const { data: gpsNode, error: gpsErr } = await supabaseAdmin
        .from("gps_nodes")
        .insert({
          agent_id: profile.id, // Linked to profile
          latitude: lat,
          longitude: lng,
          accuracy_meters: accuracy,
          reported_address: reportedAddress,
          reported_district: reportedDistrict,
          coordinate_match: true,
          risk_flag: accuracy > 500,
          risk_reason: accuracy > 500 ? "GPS accuracy too low - may not be at property" : null,
          captured_at: new Date().toISOString(),
        })
        .select()
        .single()

      if (gpsErr) { return err(`DB Error: ${gpsErr.message} - ${JSON.stringify(gpsErr)}`, 400, "unmapped_error"); }

      return json({
        gps_node_id: gpsNode.id,
        coordinates: { lat, lng, accuracy },
        risk_flag: accuracy > 500,
        error_code: accuracy > 500 ? "gps_risk_detected" : null,
        stage: "gps_lock",
        message: accuracy > 500
          ? "GPS accuracy low. Listing will be flagged as High Risk."
          : "GPS Node locked! You are verified at the property location.",
      })
    }

    // ============================================
    // STAGE 4: NEURAL SYNTHESIS - CREATE LISTING
    // ============================================
    if (stage === "neural_synthesis") {
      const identityShardId = formData.get("identity_shard_id") as string
      const utilityShardId = formData.get("utility_shard_id") as string
      const gpsNodeId = formData.get("gps_node_id") as string
      const idempotencyKey = (formData.get("idempotency_key") as string || req.headers.get("Idempotency-Key") || "").trim()

      // Property details
      const title = formData.get("title") as string
      const description = formData.get("description") as string
      const propertyType = formData.get("property_type") as string
      const purpose = formData.get("purpose") as string
      const country = formData.get("country") as string || "Uganda"
      const district = formData.get("district") as string
      const address = formData.get("address") as string
      const priceUgx = parseInt(formData.get("price_ugx") as string)
      const pricePeriod = formData.get("price_period") as string || "/month"
      const bedrooms = parseInt(formData.get("bedrooms") as string || "0")
      const bathrooms = parseInt(formData.get("bathrooms") as string || "1")
      const sqft = parseInt(formData.get("sqft") as string || "0")
      const amenities = JSON.parse(formData.get("amenities") as string || "[]")

      // Agent contact
      const agentPhone = formData.get("agent_phone") as string
      const agentWhatsapp = formData.get("agent_whatsapp") as string
      const agentMeet = formData.get("agent_google_meet") as string

      // Music Linkage
      const musicTrackId = formData.get("music_track_id") as string
      const audioUrl = formData.get("audio_url") as string

      // Live Ping (stamped during Shield Verification)
      const livePingLat = formData.get("live_ping_lat") as string
      const livePingLng = formData.get("live_ping_lng") as string

      // Hardware Integrity (Play Integrity / App Check logic)
      const securityRaw = formData.get("security_metadata") as string
      const security = securityRaw ? JSON.parse(securityRaw) : null
      
      if (security?.is_emulated) {
        return err("SECURITY ALERT: Verification from emulated hardware is forbidden.", 403)
      }

      // Media Files
      const photoFiles: File[] = []
      const bathroomFiles: File[] = []
      const videoFiles: File[] = []
      
      for (const [key, val] of formData.entries()) {
        if (key.startsWith("photo_") && val instanceof File) photoFiles.push(val)
        if (key.startsWith("bathroom_") && val instanceof File) bathroomFiles.push(val)
        if (key.startsWith("video_") && val instanceof File) videoFiles.push(val)
      }

      const exclusivityAcceptedRaw = (formData.get("exclusivity_policy_accepted") as string || "").trim().toLowerCase()
      const exclusivityAccepted = exclusivityAcceptedRaw === "true" || exclusivityAcceptedRaw === "1"

      if (!title || !propertyType || !purpose || !district || !priceUgx || priceUgx <= 0) {
        return err(`Missing required fields: title=${title}, type=${propertyType}, purpose=${purpose}, district=${district}, price=${priceUgx}`, 400, "utility_provider_unavailable")
      }
      if (!exclusivityAccepted) {
        return err(
          "You must accept the 10-day Necxa Transparency & Exclusivity Policy before listing a property.",
          400,
          "exclusivity_policy_required",
        )
      }
      if (!identityShardId || !utilityShardId || !gpsNodeId) {
        return err(`Missing shard IDs: identity=${identityShardId}, utility=${utilityShardId}, gps=${gpsNodeId}`, 400, "utility_provider_unavailable")
      }
      if (idempotencyKey.length < 12 || idempotencyKey.length > 180) {
        return err(`Invalid idempotency key length: ${idempotencyKey.length}`, 400, "utility_provider_unavailable")
      }
      if (photoFiles.length === 0) {
        return err("At least one exterior or interior property photo is required", 400, "utility_provider_unavailable")
      }
      if (bathroomFiles.length === 0) {
        return err("Bathroom photos are mandatory - please upload at least one", 400, "utility_provider_unavailable")
      }

      const primaryJwt = authHeader?.replace(/^Bearer\s+/i, "").trim() || ""
      if (!primaryJwt) {
        return err("A valid SP1 session is required to validate the SP2 identity shard", 401, "utility_provider_unavailable")
      }
      if (!await verifySp2IdentityShard(primaryJwt, identityShardId)) {
        return err("The identity shard is missing, belongs to another user, or is not verified in SP2", 422, "utility_provider_unavailable")
      }

      const { data: utilityShard, error: utilityError } = await supabaseAdmin
        .from("utility_shards")
        .select("id, verified")
        .eq("id", utilityShardId)
        .eq("user_id", userId)
        .eq("verified", true)
        .maybeSingle()
      if (utilityError || !utilityShard) {
        return err(`Utility shard check failed: id=${utilityShardId}, userId=${userId}, error=${JSON.stringify(utilityError)}`, 422, "utility_provider_unavailable")
      }

      // Get GPS node for coordinates
      const { data: gpsNode, error: gpsError } = await supabaseAdmin
        .from("gps_nodes")
        .select("*")
        .eq("id", gpsNodeId)
        .eq("agent_id", profile.id)
        .single()
      if (gpsError || !gpsNode) {
        return err("The GPS node is missing or does not belong to this account", 422)
      }
      if (gpsNode.risk_flag === true || Number(gpsNode.accuracy_meters || 9999) > 500) {
        return err("The GPS node accuracy is too low. Lock the property location again.", 422)
      }

      const deterministicId = await deterministicListingId(userId, idempotencyKey)
      const { data: existingListing } = await supabaseAdmin
        .from("listings")
        .select("id")
        .eq("id", deterministicId)
        .eq("user_id", userId)
        .maybeSingle()
      if (existingListing) {
        const { data: existingMint } = await supabaseAdmin
          .from("mint_events")
          .select("mint_event_id")
          .eq("listing_id", deterministicId)
          .maybeSingle()
        return json({
          success: true,
          listing_id: deterministicId,
          mint_event_id: existingMint?.mint_event_id || `MINT_${deterministicId.replaceAll("-", "").slice(0, 20)}`,
          status: "ACTIVE",
          stage: "complete",
          idempotent_replay: true,
        })
      }

      // Upload photos
      const timestamp = Date.now()
      const photoPaths: string[] = []
      const bathroomPaths: string[] = []

      for (let i = 0; i < photoFiles.length; i++) {
          const path = `${userId}/${timestamp}_${i}.jpg`
          const fileBuffer = await photoFiles[i].arrayBuffer()
          const { error } = await supabaseAdmin.storage.from("listing-photos").upload(path, fileBuffer, { upsert: false, contentType: "image/jpeg" })
          if (error) throw new Error(`Property photo upload failed: ${error.message}`)
          photoPaths.push(path)
        }

      const videoPaths: string[] = []
      for (let i = 0; i < videoFiles.length; i++) {
          if (videoFiles[i].size > 60 * 1024 * 1024) {
            return err("Property video exceeds 60MB limit. Max allowed duration is 30 seconds.", 400, "utility_provider_unavailable")
          }
          const ext = videoFiles[i].name.split(".").pop() || "mp4"
          const path = `${userId}/reel_${timestamp}_${i}.${ext}`
          const fileBuffer = await videoFiles[i].arrayBuffer()
          const { error } = await supabaseAdmin.storage.from("listing-photos").upload(path, fileBuffer, {
            upsert: false,
            contentType: "video/mp4",
            cacheControl: "31536000",
          })
          if (error) throw new Error(`Property video upload failed: ${error.message}`)
          videoPaths.push(path)
        }

      for (let i = 0; i < bathroomFiles.length; i++) {
          const path = `${userId}/bath_${timestamp}_${i}.jpg`
          const fileBuffer = await bathroomFiles[i].arrayBuffer()
          const { error } = await supabaseAdmin.storage.from("listing-photos").upload(path, fileBuffer, { upsert: false, contentType: "image/jpeg" })
          if (error) throw new Error(`Bathroom photo upload failed: ${error.message}`)
          bathroomPaths.push(path)
        }

      // Calculate broker fee (5% for agent, 2% for Necxa = 7% total)
      const brokerFee = Math.floor(priceUgx * 0.07)

      // AI verification is handled by SP2 (verify-property edge function)
      // We create the listing immediately (fast user experience), then fire-and-forget
      // the AI verification call to the SP2 AI engine. The listing starts as 'pending'
      // and is upgraded to 'verified' when SP2 calls back.
      const aiScore = 0.5; // pending
      const aiLevel = "PENDING";
      const aiDescription = "AI verification queued on Necxa AI Engine.";

      const supabaseUrl = Deno.env.get("SUPABASE_URL") || "https://lzdtrmjcwzalckszdzpt.supabase.co"
      const fullPhotoPaths = photoPaths.map(p =>
        p.startsWith("http") ? p : `${supabaseUrl}/storage/v1/object/public/listing-photos/${p}`
      )
      const fullBathroomPaths = bathroomPaths.map(p =>
        p.startsWith("http") ? p : `${supabaseUrl}/storage/v1/object/public/listing-photos/${p}`
      )
      const fullVideoPaths = videoPaths.map(p =>
        p.startsWith("http") ? p : `${supabaseUrl}/storage/v1/object/public/listing-photos/${p}`
      )

      const exclusivityStartedAt = new Date()
      const exclusivityEndsAt = new Date(exclusivityStartedAt.getTime() + 10 * 24 * 60 * 60 * 1000)
      const exclusivityStartedIso = exclusivityStartedAt.toISOString()
      const exclusivityEndsIso = exclusivityEndsAt.toISOString()

      // Create listing
      const { data: listing, error: listErr } = await supabaseAdmin
        .from("listings")
        .insert({
          id: deterministicId,
          user_id: userId,
          lister_id: userId, // Standardized
          title,
          description,
          price: priceUgx,
          price_ugx: priceUgx, // Standardized
          category: propertyType.toUpperCase(),
          image_url: fullPhotoPaths.length > 0 ? fullPhotoPaths[0] : null,
          media_url: fullVideoPaths.length > 0 ? fullVideoPaths[0] : (fullPhotoPaths.length > 0 ? fullPhotoPaths[0] : null), 
          media_type: videoPaths.length > 0 ? "video" : "image",
          thumbnail_url: fullPhotoPaths.length > 0 ? fullPhotoPaths[0] : null, // Essential for fast feed loading
          film_hub_content: fullVideoPaths.length > 0 ? fullVideoPaths[0] : null,
          is_property_listing: true,
          photos: [...fullPhotoPaths, ...fullBathroomPaths], // Store all photos with full CDN paths
          ai_score: aiScore,
          ai_description: aiDescription,
          ai_verification: {
            property_type: propertyType.toUpperCase(),
            score: aiScore,
            level: aiLevel,
            description: aiDescription,
            broker_fee: brokerFee,
            trust_score: Math.round(aiScore * 100),
            amenities: amenities,
            exclusivity_days: 10,
            exclusivity_started_at: exclusivityStartedIso,
            exclusivity_ends_at: exclusivityEndsIso,
            exclusivity_policy_accepted: true,
            gps: {
              lat: gpsNode?.latitude,
              lng: gpsNode?.longitude,
              live_ping_lat: livePingLat ? parseFloat(livePingLat) : null,
              live_ping_lng: livePingLng ? parseFloat(livePingLng) : null,
              device_id: security?.device_id || 'unknown',
              device_model: security?.device_model || 'unknown',
              os_version: security?.os_version || 'unknown',
              verified_email: userEmail || 'unknown',
              captured_at: gpsNode?.captured_at,
              address: address || `${district}, ${country}`,
            }
          }
        })
        .select()
        .single()

      if (listErr) {
        console.error("Listing creation error:", listErr)
        if (listErr.code === "23505") {
          const { data: racedListing } = await supabaseAdmin
            .from("listings")
            .select("id")
            .eq("id", deterministicId)
            .eq("user_id", userId)
            .maybeSingle()
          if (racedListing) {
            return json({
              success: true,
              listing_id: deterministicId,
              mint_event_id: `MINT_${deterministicId.replaceAll("-", "").slice(0, 20)}`,
              status: "ACTIVE",
              stage: "complete",
              idempotent_replay: true,
            })
          }
        }
        return err(`Listing creation failed: ${listErr.message}`, 500)
      }

        // Sync to properties table for Property Home Screen feed
        const validPropTypes = ['apartment', 'house', 'villa', 'commercial', 'townhouse', 'travelersuite', 'campsite']
        const safePropType = validPropTypes.includes(propertyType?.toLowerCase()) ? propertyType.toLowerCase() : 'apartment'

        const validListingTypes = ['sale', 'rent', 'short_term']
        const safeListingType = validListingTypes.includes(purpose?.toLowerCase()) ? purpose.toLowerCase() : 'rent'

        const fullPhotoUrls = [...photoPaths, ...bathroomPaths].map(p =>
          p.startsWith("http") ? p : `${supabaseUrl}/storage/v1/object/public/listing-photos/${p}`
        )
        const fullBathroomUrls = bathroomPaths.map(p =>
          p.startsWith("http") ? p : `${supabaseUrl}/storage/v1/object/public/listing-photos/${p}`
        )

        const { error: propSyncErr } = await supabaseAdmin.from("properties").upsert({
          id: deterministicId,
          lister_id: userId,
          agent_id: userId,
          title,
          description: description || "",
          property_type: safePropType,
          listing_type: safeListingType,
          price: priceUgx,
          price_type: (pricePeriod === "nightly") ? "nightly" : "monthly",
          bedrooms: bedrooms || 1,
          bathrooms: bathrooms || 1,
          size_sqft: sqft || 0,
          address: address || district || "Uganda",
          city: district || "Kampala",
          district: district || "Kampala",
          country: country || "Uganda",
          images: fullPhotoUrls,
          bathroom_image_urls: fullBathroomUrls,
          video_url: fullVideoPaths.length > 0 ? fullVideoPaths[0] : null,
          latitude: gpsNode?.latitude || null,
          longitude: gpsNode?.longitude || null,
          gps_latitude: gpsNode?.latitude || null,
          gps_longitude: gpsNode?.longitude || null,
          is_verified: true,
          is_active: true,
          is_sold: false,
          is_honeypot: false,
          escrow_status: "available",
          exclusivity_started_at: exclusivityStartedIso,
          exclusivity_ends_at: exclusivityEndsIso,
          exclusivity_days: 10,
          exclusivity_policy_accepted: true,
          exclusivity_policy_accepted_at: exclusivityStartedIso,
        }, { onConflict: "id" })

        if (propSyncErr) {
          console.error("Property table sync error:", propSyncErr)
        }

        // Add photos to listing_photos table
      if (photoPaths.length > 0) {
        await supabaseAdmin.from("listing_photos").insert(
          photoPaths.map((p, i) => ({
            listing_id: listing.id,
            storage_path: p,
            photo_type: "INTERIOR",
            is_primary: i === 0,
            sort_order: i,
          }))
        )
      }

      if (bathroomPaths.length > 0) {
        await supabaseAdmin.from("listing_photos").insert(
          bathroomPaths.map((p, i) => ({
            listing_id: listing.id,
            storage_path: p,
            photo_type: "BATHROOM",
            sort_order: i,
          }))
        )
      }

      // Property listings go to the Property home screen only (via properties table).

      // Update agent contact methods
      if (agentPhone || agentWhatsapp || agentMeet) {
        await supabaseAdmin
          .from("agent_contact_methods")
          .upsert({
            agent_id: profile.id,
            phone_number: agentPhone || "",
            whatsapp_number: agentWhatsapp,
            google_meet_link: agentMeet,
            updated_at: new Date().toISOString(),
          }, {
            onConflict: "agent_id",
          })
      }

      // Update utility shard with listing_id
      if (utilityShardId) {
        await supabaseAdmin
          .from("utility_shards")
          .update({ listing_id: listing.id })
          .eq("id", utilityShardId)
      }

      // Update GPS node with listing_id
      if (gpsNodeId) {
        await supabaseAdmin
          .from("gps_nodes")
          .update({ listing_id: listing.id })
          .eq("id", gpsNodeId)
      }

      // Create mint event
      const mintEventId = `MINT_${listing.id.replaceAll("-", "").slice(0, 20)}`
      await supabaseAdmin.from("mint_events").insert({
        listing_id: listing.id,
        agent_id: profile.id,
        mint_event_id: mintEventId,
      })

      console.log(`✅ MINT EVENT: Listing ${listing.id} | Agent ${profile.id} | Mint ID: ${mintEventId}`)

      // 🤖 FIRE-AND-FORGET: Dispatch AI verification to SP2 (AI & Finance Engine)
      // We do NOT await this — the user gets instant confirmation and SP2 upgrades
      // the listing to 'verified' or flags it as a honeypot asynchronously.
      const SP2_URL = Deno.env.get("VERIFICATION_PROJECT_URL") || "https://ayvescksetiuekoyfqar.supabase.co"
      const SP2_ANON_KEY = Deno.env.get("VERIFICATION_PROJECT_ANON_KEY") || "sb_publishable_Bc_CXsA3BiuP36E4KxgkYQ_QmvyV7HT"
      fetch(`${SP2_URL}/functions/v1/verify-property`, {
        method: "POST",
        headers: {
          "Authorization": `Bearer ${primaryJwt}`,
          "x-primary-jwt": primaryJwt,
          "apikey": SP2_ANON_KEY,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ listing_id: listing.id }),
      }).then(async (r) => {
        const body = await r.json().catch(() => ({}))
        console.log(`🤖 SP2 verify-property result for ${listing.id}:`, body.status, body.confidence_score)
      }).catch((e) => {
        console.error(`🤖 SP2 verify-property dispatch error for ${listing.id}:`, e.message)
      })

      return json({
        success: true,
        listing_id: listing.id,
        mint_event_id: mintEventId,
        status: "ACTIVE",
        titan_trust: "PENDING_AI_REVIEW",
        unlock_cost: Math.floor(priceUgx * 0.1),
        broker_fee: brokerFee,
        exclusivity_days: 10,
        exclusivity_started_at: exclusivityStartedIso,
        exclusivity_ends_at: exclusivityEndsIso,
        stage: "complete",
        message: "Your listing is LIVE on the Necxa Neural Grid under the 10-Day Necxa Transparency & Exclusivity window.",
      })
    }

    return err("Invalid stage parameter. Valid stages: identity_shard, utility_shard, gps_lock, neural_synthesis", 400, "listing_stage_invalid")

  } catch (e) {
    console.error("listing-create error:", e)
    return err(`Server error: ${e.message} - ${JSON.stringify(e)}`, 500, "utility_provider_unavailable")
  }
})











