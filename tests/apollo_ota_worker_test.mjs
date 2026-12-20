// Offline test for cloud/apollo-ota/worker.js: fake KV, fake Access, real WebCrypto.
// Run: node tests/apollo_ota_worker_test.mjs
import assert from "node:assert/strict";
import { createHash, generateKeyPairSync, createSign } from "node:crypto";

globalThis.FixedLengthStream = class {
  constructor() {
    const t = new TransformStream();
    this.readable = t.readable;
    this.writable = t.writable;
  }
};
if (!crypto.subtle.timingSafeEqual) {
  crypto.subtle.timingSafeEqual = (a, b) => a.length === b.length && a.every((x, i) => x === b[i]);
}

const { default: worker } = await import("../cloud/apollo-ota/worker.js");

class KV {
  constructor() { this.m = new Map(); }
  async get(k, type) {
    const v = this.m.get(k);
    if (v === undefined) return null;
    return type === "arrayBuffer" ? v : typeof v === "string" ? v : new TextDecoder().decode(v);
  }
  async put(k, v) { this.m.set(k, v); }
  async delete(k) { this.m.delete(k); }
  async list({ prefix = "" } = {}) {
    return { keys: [...this.m.keys()].filter((k) => k.startsWith(prefix)).sort().map((name) => ({ name })) };
  }
}

const TEAM = "https://example.cloudflareaccess.com";
const AUD = "aud123";
const UPLOAD = "upload-secret";
const env = { KV: new KV(), APPS: "apollo", TEAM, AUD, TOKEN_SHA: createHash("sha256").update(UPLOAD).digest("hex") };
const HOST = "https://apollo-ota.example.workers.dev";

const { privateKey, publicKey } = generateKeyPairSync("rsa", { modulusLength: 2048 });
const jwk = { ...publicKey.export({ format: "jwk" }), kid: "k1", alg: "RS256" };
globalThis.fetch = async (url) => {
  assert.equal(String(url), TEAM + "/cdn-cgi/access/certs");
  return new Response(JSON.stringify({ keys: [jwk] }));
};
const b64u = (b) => Buffer.from(b).toString("base64url");
function accessJwt(aud = AUD) {
  const h = b64u(JSON.stringify({ alg: "RS256", kid: "k1" }));
  const p = b64u(JSON.stringify({ iss: TEAM, aud: [aud], exp: Math.floor(Date.now() / 1000) + 600 }));
  const s = createSign("RSA-SHA256").update(h + "." + p).sign(privateKey);
  return h + "." + p + "." + b64u(s);
}

const call = (method, path, { body, headers = {} } = {}) =>
  worker.fetch(new Request(HOST + path, { method, body, headers }), env);
const put = (path, body, token = UPLOAD) => call("PUT", path, { body, headers: { "x-upload-token": token } });

async function publish(buildId, bytes) {
  const half = Math.ceil(bytes.length / 2);
  assert.equal((await put(`/u/apollo/chunk/${buildId}/0`, bytes.slice(0, half))).status, 200);
  assert.equal((await put(`/u/apollo/chunk/${buildId}/1`, bytes.slice(half))).status, 200);
  const meta = { bundleId: "com.christianselig.Apollo", version: "1.15.11", build: buildId, buildId, title: "Apollo",
    size: bytes.length, chunks: 2, note: "test <b>" };
  return put("/u/apollo/meta", JSON.stringify(meta));
}

// Uploads need the token and a known app.
assert.equal((await put("/u/apollo/chunk/b1/0", "x", "wrong")).status, 404);
assert.equal((await put("/u/other/chunk/b1/0", "x")).status, 404);
assert.equal((await call("GET", "/u/apollo/meta")).status, 404);

// Meta that names chunks that were never uploaded is refused.
const missing = await put("/u/apollo/meta", JSON.stringify({ bundleId: "x", buildId: "zz", size: 1, chunks: 1 }));
assert.equal(missing.status, 409);

const first = new Uint8Array(1000).map((_, i) => i % 251);
assert.equal((await publish("b1", first)).status, 200);

// The page needs a valid Access login.
assert.equal((await call("GET", "/install")).status, 403);
assert.equal((await call("GET", "/install", { headers: { "cf-access-jwt-assertion": accessJwt("other") } })).status, 403);
const page = await (await call("GET", "/install", { headers: { "cf-access-jwt-assertion": accessJwt() } })).text();
assert.match(page, /Version 1\.15\.11 \(b1\)/);
assert.match(page, /test &lt;b&gt;/, "note is escaped");
const manifestUrl = decodeURIComponent(page.match(/itms-services:\/\/\?action=download-manifest&amp;url=([^"]+)|itms-services:\/\/\?action=download-manifest&url=([^"]+)/).slice(1).find(Boolean));
const path = new URL(manifestUrl).pathname;
assert.match(path, /^\/d\/\d+-[0-9a-f]{64}\/apollo\/manifest\.plist$/);

const manifest = await (await call("GET", path)).text();
assert.match(manifest, /<string>com\.christianselig\.Apollo<\/string>/);
const ipaPath = new URL(manifest.match(/<key>url<\/key><string>([^<]+)</)[1]).pathname;
const got = new Uint8Array(await (await call("GET", ipaPath)).arrayBuffer());
assert.deepEqual(got, first);
assert.equal((await call("HEAD", ipaPath)).headers.get("content-length"), "1000");

// A forged or expired token is refused.
const exp = Math.floor(Date.now() / 1000) - 5;
assert.equal((await call("GET", `/d/${exp}-${"0".repeat(64)}/apollo/manifest.plist`)).status, 403);
assert.equal((await call("GET", path.replace(/-[0-9a-f]{4}/, "-0000"))).status, 403);

// A second build replaces the first; old chunks stay for in-flight installs, then get swept.
const second = new Uint8Array(500).fill(7);
assert.equal((await publish("b2", second)).status, 200);
assert.deepEqual(new Uint8Array(await (await call("GET", ipaPath)).arrayBuffer()), second);
assert.ok(env.KV.m.has("chunk:apollo:b1:0"), "previous build kept during its retirement window");
env.KV.m.delete("retire:apollo:b1");
assert.equal((await publish("b3", second)).status, 200);
assert.ok(!env.KV.m.has("chunk:apollo:b1:0"), "previous build swept after its window");
assert.ok(env.KV.m.has("chunk:apollo:b2:0") && env.KV.m.has("chunk:apollo:b3:1"));

// Nothing else is served.
assert.equal((await call("GET", "/")).status, 404);
assert.equal((await call("POST", "/install")).status, 404);

console.log("apollo-ota worker: all checks passed");
