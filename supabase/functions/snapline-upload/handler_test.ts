import { deepEqual, equal, match } from "node:assert/strict";
import { createHash } from "node:crypto";
import { upload } from "../../../Sources/Snapline/Resources/snapline-upload.ts";

const token = "b".repeat(64);
const hash = createHash("sha256").update(token).digest("hex");
const png = Uint8Array.from(
  atob(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=",
  ),
  (x) => x.charCodeAt(0),
);
const address = "https://example.invalid/functions/v1/snapline-upload";

function request(
  body: Uint8Array | null = png,
  type = "image/png",
  key = token,
) {
  return new Request(address, {
    method: body ? "POST" : "GET",
    headers: { authorization: "Bearer " + key, "content-type": type },
    body: body && new Uint8Array(body),
  });
}

Deno.test("authentication, connection probe and input limits run before Storage", async () => {
  let touched = false;
  const connect = () => {
    touched = true;
    throw Error();
  };
  equal((await upload(request(), "", connect)).status, 503);
  equal(
    (await upload(request(png, "image/png", "0".repeat(64)), hash, connect))
      .status,
    401,
  );
  equal((await upload(request(null), hash, connect)).status, 200);
  equal((await upload(request(png, "text/plain"), hash, connect)).status, 415);
  equal(
    (await upload(request(new Uint8Array(100)), hash, connect)).status,
    415,
  );
  equal(
    (await upload(request(new Uint8Array(6_000_001)), hash, connect)).status,
    413,
  );
  equal(touched, false);
});

function fixture(
  options: { isPublic?: boolean; full?: boolean; signingFails?: boolean } = {},
) {
  const removed: string[] = [];
  const saved: string[] = [];
  const expired = crypto.randomUUID() + ".png";
  const objects = [
    { name: expired, created_at: new Date(0).toISOString() },
    { name: "unrelated.png", created_at: new Date(0).toISOString() },
    ...Array.from({ length: options.full ? 149 : 1 }, () => ({
      name: crypto.randomUUID() + ".png",
      created_at: new Date().toISOString(),
    })),
  ];
  const storage = {
    listBuckets: () => ({
      data: [{ id: "snapline-links", public: options.isPublic ?? false }],
    }),
    from: (name: string) => {
      equal(name, "snapline-links");
      return {
        list: () => ({ data: objects }),
        remove: (paths: string[]) => {
          removed.push(...paths);
          return {};
        },
        upload: (path: string, bytes: Uint8Array) => {
          deepEqual(bytes, png);
          saved.push(path);
          return {};
        },
        createSignedUrl: (path: string, seconds: number) => {
          equal(seconds, 86400);
          equal(path, saved[0]);
          return options.signingFails
            ? { error: "failed" }
            : { data: { signedUrl: "signed" } };
        },
      };
    },
  };
  const connect = () =>
    ({ storage }) as unknown as ReturnType<
      NonNullable<Parameters<typeof upload>[2]>
    >;
  return { connect, saved, removed, expired };
}

Deno.test("only stale Snapline PNGs are swept and the new link lasts 24 hours", async () => {
  const f = fixture();
  const result = await upload(request(), hash, f.connect);
  equal(result.status, 200);
  deepEqual(await result.json(), { url: "signed" });
  deepEqual(f.removed, ["v1/" + f.expired]);
  match(f.saved[0], /^v1\/[a-f0-9-]{36}\.png$/);
});

Deno.test("public and full buckets reject uploads, signing failure removes the new object", async () => {
  const open = fixture({ isPublic: true }),
    full = fixture({ full: true }),
    fail = fixture({ signingFails: true });
  equal((await upload(request(), hash, open.connect)).status, 503);
  deepEqual(open.removed, []);
  deepEqual(open.saved, []);
  equal((await upload(request(), hash, full.connect)).status, 507);
  deepEqual(full.saved, []);
  equal((await upload(request(), hash, fail.connect)).status, 502);
  deepEqual(fail.removed, ["v1/" + fail.expired, fail.saved[0]]);
});
