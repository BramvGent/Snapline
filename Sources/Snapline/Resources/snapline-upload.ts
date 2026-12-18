import { createHash, timingSafeEqual } from "node:crypto";
import {
  createClient,
  type SupabaseClient,
} from "npm:@supabase/supabase-js@2.120.1";

const bucket = "snapline-links";
const maxBytes = 6_000_000;
const lifetime = 24 * 60 * 60;
const maxFiles = 150;
const signature = [137, 80, 78, 71, 13, 10, 26, 10];

function failure(status: number) {
  return new Response(null, { status });
}

// A dedicated, private bucket needs no client-side Storage policies. Refuse to
// use it if someone has since switched it to public in the dashboard.
async function prepareStorage(client: SupabaseClient) {
  const storage = client.storage;
  const buckets = await storage.listBuckets({ search: bucket });
  if (buckets.error) throw buckets.error;
  const existing = buckets.data.find((item) => item.id === bucket);
  if (!existing) {
    const created = await storage.createBucket(bucket, {
      public: false,
      allowedMimeTypes: ["image/png"],
      fileSizeLimit: maxBytes,
    });
    if (created.error) throw created.error;
  } else if (existing.public !== false) {
    throw new Error("Private storage required");
  }

  // Sweep on upload so idle experiments don't need a scheduled service.
  // Leave an hour between link expiry and removal for clock skew and signing.
  const files = storage.from(bucket);
  const { data, error: listError } = await files.list("v1", {
    limit: maxFiles + 1,
  });
  if (listError) throw listError;
  const cutoff = Date.now() - (lifetime + 3600) * 1000;
  const expired = data.filter((file) =>
    /^[0-9a-f-]{36}\.png$/.test(file.name) && file.created_at &&
    Date.parse(file.created_at) < cutoff
  ).map((file) => "v1/" + file.name);
  if (expired.length) {
    const removed = await files.remove(expired);
    if (removed.error) throw removed.error;
  }
  return data.length - expired.length < maxFiles ? files : null;
}

function admin() {
  const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
  return createClient(
    Deno.env.get("SUPABASE_URL")!,
    keys.default ?? Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
    { auth: { persistSession: false, autoRefreshToken: false } },
  );
}

export async function upload(
  req: Request,
  expectedHash: string,
  connect = admin,
) {
  if (req.method !== "POST" && req.method !== "GET") return failure(405);
  if (!/^[a-f0-9]{64}$/.test(expectedHash)) return failure(503);
  const provided = req.headers.get("authorization") ?? "";
  const digest = createHash("sha256").update(provided.slice(7)).digest("hex");
  const bytes = new TextEncoder();
  if (
    !/^Bearer [a-f0-9]{64}$/.test(provided) ||
    !timingSafeEqual(bytes.encode(digest), bytes.encode(expectedHash))
  ) {
    return failure(401);
  }
  if (req.method === "GET") {
    return Response.json({ snapline: 1 }, {
      headers: { "Cache-Control": "no-store" },
    });
  }
  if (req.headers.get("content-type") !== "image/png" || !req.body) {
    return failure(415);
  }
  if (Number(req.headers.get("content-length")) > maxBytes) return failure(413);

  try {
    let count = 0;
    const chunks: Uint8Array[] = [];
    for await (const chunk of req.body) {
      count += chunk.byteLength;
      if (count > maxBytes) return failure(413);
      chunks.push(chunk);
    }
    const png = new Uint8Array(count);
    let offset = 0;
    for (const chunk of chunks) {
      png.set(chunk, offset);
      offset += chunk.byteLength;
    }
    if (!signature.every((byte, i) => byte === png[i])) return failure(415);

    const files = await prepareStorage(connect());
    if (!files) return failure(507);
    const path = "v1/" + crypto.randomUUID() + ".png";
    const saved = await files.upload(path, png, {
      contentType: "image/png",
      cacheControl: "0",
    });
    if (saved.error) return failure(502);
    try {
      const signed = await files.createSignedUrl(path, lifetime);
      if (!signed.data?.signedUrl) throw new Error("Signing failed");
      return Response.json({ url: signed.data.signedUrl }, {
        headers: { "Cache-Control": "no-store" },
      });
    } catch {
      await files.remove([path]);
      return failure(502);
    }
  } catch {
    // Don't expose credentials, signed URLs or details from the Storage API.
    return failure(503);
  }
}
