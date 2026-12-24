import assert from "node:assert/strict";
import { after, before, test } from "node:test";

import { server } from "../server.js";

let url;

before(async () => {
  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  url = `http://127.0.0.1:${server.address().port}`;
});

after(() => server.close());

test("GET / reports the running revision", async () => {
  process.env.K_SERVICE = "demo-api";
  process.env.K_REVISION = "demo-api-00001";
  const res = await fetch(`${url}/`);
  assert.equal(res.status, 200);
  assert.deepEqual(await res.json(), {
    service: "demo-api",
    revision: "demo-api-00001",
    status: "ok",
  });
});

test("GET /health returns ok, with or without a query string", async () => {
  for (const path of ["/health", "/health?a=1"]) {
    const res = await fetch(url + path);
    assert.equal(res.status, 200);
    assert.deepEqual(await res.json(), { status: "ok" });
  }
});

test("unknown paths return 404 with security headers", async () => {
  for (const path of ["/missing", "/constructor"]) {
    const res = await fetch(url + path);
    assert.equal(res.status, 404);
    assert.equal(res.headers.get("x-content-type-options"), "nosniff");
    assert.equal(res.headers.get("cache-control"), "no-store");
  }
});

test("other methods return 405", async () => {
  const res = await fetch(`${url}/`, { method: "POST", body: "x" });
  assert.equal(res.status, 405);
});
