export interface Env {
  SUPABASE_ORIGIN: string;
  MEDIA_BUCKET?: R2Bucket;
}

const PUBLIC_BUCKET_ALLOWLIST = new Set([
  "community-media",
  "listing-photos",
  "artist-media",
  "avatars",
  "music",
]);

const BLOCKED_PATH_MARKERS = [
  "/functions/v1/",
  "/storage/v1/object/sign/",
  "/storage/v1/object/authenticated/",
  "/kyc",
  "/identity",
  "/receipt",
  "/invoice",
  "/wallet",
  "/ledger",
  "/payment",
];

const NO_STORE_HEADERS: Record<string, string> = {
  "Cache-Control": "no-store, private, max-age=0, must-revalidate",
  "CDN-Cache-Control": "no-store",
  "Cloudflare-CDN-Cache-Control": "no-store",
  "X-Content-Type-Options": "nosniff",
  "X-Necxa-Cache": "BYPASS",
};

const EDGE_TTL_SECONDS = 2_592_000; // 30 days
const BROWSER_TTL_SECONDS = 604_800; // 7 days

function deny(message: string, status: number): Response {
  return new Response(JSON.stringify({ error: message }), {
    status,
    headers: {
      ...NO_STORE_HEADERS,
      "Content-Type": "application/json",
    },
  });
}

function isAllowedPublicMediaPath(pathname: string): boolean {
  const lower = pathname.toLowerCase();
  for (const marker of BLOCKED_PATH_MARKERS) {
    if (lower.includes(marker)) return false;
  }

  const prefix = "/storage/v1/object/public/";
  if (!pathname.startsWith(prefix)) return false;

  const rest = pathname.slice(prefix.length);
  const bucket = rest.split("/")[0];
  if (!bucket || !PUBLIC_BUCKET_ALLOWLIST.has(bucket)) return false;

  // Prevent path traversal segments.
  if (rest.includes("..")) return false;
  return true;
}

function buildNormalizedOriginUrl(origin: string, reqUrl: URL): string {
  const target = new URL(reqUrl.pathname, origin);
  // Allow only deterministic, safe image-transform query params in cache key.
  for (const key of ["width", "height", "quality", "format", "resize"]) {
    const val = reqUrl.searchParams.get(key);
    if (val && /^[a-zA-Z0-9_-]+$/.test(val)) {
      target.searchParams.set(key, val);
    }
  }
  return target.toString();
}

export default {
  async fetch(
    request: Request,
    env: Env,
    ctx: ExecutionContext,
  ): Promise<Response> {
    if (request.method === "OPTIONS") {
      return new Response(null, {
        status: 204,
        headers: {
          "Access-Control-Allow-Origin": "*",
          "Access-Control-Allow-Methods": "GET, HEAD, OPTIONS",
          "Access-Control-Allow-Headers": "Range, If-None-Match",
          "Access-Control-Max-Age": "86400",
        },
      });
    }

    if (request.method !== "GET" && request.method !== "HEAD") {
      return deny("Method not allowed", 405);
    }

    const reqUrl = new URL(request.url);
    if (reqUrl.pathname === "/health") {
      return new Response(
        JSON.stringify({ ok: true, service: "necxa-media-cdn" }),
        {
          status: 200,
          headers: { ...NO_STORE_HEADERS, "Content-Type": "application/json" },
        },
      );
    }

    // Serve strictly allow-listed public campaign banners directly from R2 (no origin fallback).
    if (/^\/campaigns\/v\d+\/[a-zA-Z0-9_-]+\.(png|jpg|jpeg|webp)$/.test(reqUrl.pathname)) {
      if (!env.MEDIA_BUCKET) {
        return deny("Campaign media bucket unavailable", 503);
      }
      const r2Key = reqUrl.pathname.slice(1);
      const obj = await env.MEDIA_BUCKET.get(r2Key);
      if (!obj) {
        return deny("Campaign asset not found", 404);
      }
      const headers = new Headers();
      obj.writeHttpMetadata(headers);
      if (!headers.get("Content-Type")) {
        headers.set("Content-Type", reqUrl.pathname.endsWith(".png") ? "image/png" : "image/jpeg");
      }
      headers.set("Cache-Control", `public, max-age=${BROWSER_TTL_SECONDS}, s-maxage=${EDGE_TTL_SECONDS}, immutable`);
      headers.set("CDN-Cache-Control", `public, max-age=${EDGE_TTL_SECONDS}`);
      headers.set("Access-Control-Allow-Origin", "*");
      headers.set("X-Content-Type-Options", "nosniff");
      headers.set("X-Necxa-Cache", "R2-CAMPAIGN");
      headers.set("ETag", obj.httpEtag);
      return new Response(request.method === "HEAD" ? null : obj.body, {
        status: 200,
        headers,
      });
    }

    if (!isAllowedPublicMediaPath(reqUrl.pathname)) {
      return deny("Path not eligible for public media CDN", 403);
    }

    // Build a deterministic, collision-free R2 key from the allowed public path + safe variant params.
    const rawPublicKey = reqUrl.pathname.slice("/storage/v1/object/public/".length);
    const variantSuffix = ["width", "height", "quality", "format", "resize"]
      .map((k) => {
        const v = reqUrl.searchParams.get(k);
        return v && /^[a-zA-Z0-9_-]+$/.test(v) ? `${k}=${v}` : null;
      })
      .filter((part): part is string => part !== null)
      .join("&");
    const r2Key = variantSuffix ? `${rawPublicKey}__${variantSuffix}` : rawPublicKey;

    const originUrl = buildNormalizedOriginUrl(
      env.SUPABASE_ORIGIN.replace(/\/+$/, ""),
      reqUrl,
    );
    const cacheKey = new Request(originUrl, { method: "GET" });
    const cache = caches.default;

    // 1. Check Cloudflare edge cache (skip partial range requests for safety).
    const hasRange = request.headers.has("Range");
    if (!hasRange) {
      const cached = await cache.match(cacheKey);
      if (cached) {
        const hitHeaders = new Headers(cached.headers);
        hitHeaders.set("X-Necxa-Cache", "HIT");
        hitHeaders.set("Access-Control-Allow-Origin", "*");
        return new Response(request.method === "HEAD" ? null : cached.body, {
          status: cached.status,
          headers: hitHeaders,
        });
      }
    }

    // 2. Check Cloudflare R2 zero-egress mirror (if bucket is bound).
    if (!hasRange && env.MEDIA_BUCKET) {
      try {
        const r2Object =
          request.method === "HEAD"
            ? await env.MEDIA_BUCKET.head(r2Key)
            : await env.MEDIA_BUCKET.get(r2Key);
        if (r2Object) {
          const r2Headers = new Headers();
          r2Object.writeHttpMetadata(r2Headers);
          r2Headers.set("ETag", r2Object.httpEtag);
          r2Headers.set("Access-Control-Allow-Origin", "*");
          r2Headers.set("X-Content-Type-Options", "nosniff");
          r2Headers.set(
            "Cache-Control",
            `public, max-age=${BROWSER_TTL_SECONDS}, s-maxage=${EDGE_TTL_SECONDS}, immutable`,
          );
          r2Headers.set("X-Necxa-Cache", "R2-HIT");
          const body =
            request.method === "HEAD" ? null : (r2Object as R2ObjectBody).body;
          const r2Response = new Response(body, {
            status: 200,
            headers: r2Headers,
          });
          if (request.method === "GET") {
            ctx.waitUntil(cache.put(cacheKey, r2Response.clone()));
          }
          return r2Response;
        }
      } catch (err) {
        console.warn("[necxa-media-cdn] R2 read skipped:", err);
      }
    }

    // 3. Fallback to authoritative Supabase Storage origin (avoids Error 1014).
    const forwardHeaders = new Headers();
    const range = request.headers.get("Range");
    if (range) forwardHeaders.set("Range", range);
    const ifNoneMatch = request.headers.get("If-None-Match");
    if (ifNoneMatch) forwardHeaders.set("If-None-Match", ifNoneMatch);

    const originRes = await fetch(originUrl, {
      method: request.method,
      headers: forwardHeaders,
    });

    const outHeaders = new Headers(originRes.headers);
    outHeaders.set("Access-Control-Allow-Origin", "*");
    outHeaders.set("X-Content-Type-Options", "nosniff");

    // Never cache error responses (including 401/402/403/404/5xx).
    if (!originRes.ok && originRes.status !== 206 && originRes.status !== 304) {
      for (const [k, v] of Object.entries(NO_STORE_HEADERS)) {
        outHeaders.set(k, v);
      }
      return new Response(originRes.body, {
        status: originRes.status,
        headers: outHeaders,
      });
    }

    outHeaders.set(
      "Cache-Control",
      `public, max-age=${BROWSER_TTL_SECONDS}, s-maxage=${EDGE_TTL_SECONDS}, immutable`,
    );
    outHeaders.set("X-Necxa-Cache", "MISS");

    const response = new Response(originRes.body, {
      status: originRes.status,
      headers: outHeaders,
    });

    if (request.method === "GET" && originRes.status === 200 && !hasRange) {
      ctx.waitUntil(cache.put(cacheKey, response.clone()));
      if (env.MEDIA_BUCKET) {
        const contentLength = Number(
          originRes.headers.get("Content-Length") || "0",
        );
        const withinMirrorLimit =
          !Number.isFinite(contentLength) ||
          contentLength === 0 ||
          contentLength <= 25 * 1024 * 1024;
        if (withinMirrorLimit) {
          const r2Copy = response.clone();
          const contentType =
            originRes.headers.get("Content-Type") || "application/octet-stream";
          ctx.waitUntil(
            r2Copy.arrayBuffer().then((buf) => {
              if (buf.byteLength > 25 * 1024 * 1024) return;
              return env.MEDIA_BUCKET!.put(r2Key, buf, {
                httpMetadata: {
                  contentType,
                  cacheControl: `public, max-age=${BROWSER_TTL_SECONDS}, s-maxage=${EDGE_TTL_SECONDS}, immutable`,
                },
              });
            }).catch((err) => {
              console.warn("[necxa-media-cdn] R2 write-through failed:", err);
            }),
          );
        }
      }
    }

    return response;
  },
};
