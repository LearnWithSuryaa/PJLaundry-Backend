import assert from "node:assert/strict";
import { once } from "node:events";
import http from "node:http";
import test from "node:test";
import { createApp } from "../src/app";
import { env } from "../src/config/env";

async function startTestServer(): Promise<{
  server: http.Server;
  baseUrl: string;
}> {
  const server = http.createServer(createApp());
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const address = server.address();
  assert(address && typeof address !== "string");
  return {
    server,
    baseUrl: `http://127.0.0.1:${address.port}`,
  };
}

test("root endpoint returns service metadata", async (t) => {
  const { server, baseUrl } = await startTestServer();
  t.after(() => server.close());

  const response = await fetch(`${baseUrl}/`);
  assert.equal(response.status, 200);
  assert.deepEqual(await response.json(), {
    name: "PJLaundry API Service",
    version: "1.0.0",
    docs: "/api/v1/health",
  });
});

test("CORS preflight honors configured origins and Supabase client headers", async (t) => {
  const { server, baseUrl } = await startTestServer();
  t.after(() => server.close());

  const allowedOrigins = env.CORS_ORIGINS.split(",").map((origin) =>
    origin.trim(),
  );
  const origin =
    allowedOrigins[0] === "*" ? "http://localhost:5173" : allowedOrigins[0];
  const response = await fetch(`${baseUrl}/api/v1/admin/session`, {
    method: "OPTIONS",
    headers: {
      Origin: origin,
      "Access-Control-Request-Method": "GET",
      "Access-Control-Request-Headers": "authorization,apikey,x-client-info",
    },
  });

  assert.equal(response.status, 204);
  assert.equal(
    response.headers.get("access-control-allow-origin"),
    allowedOrigins[0] === "*" ? "*" : origin,
  );
  const allowedHeaders = response.headers
    .get("access-control-allow-headers")
    ?.toLowerCase();
  assert(allowedHeaders?.includes("authorization"));
  assert(allowedHeaders?.includes("apikey"));
  assert(allowedHeaders?.includes("x-client-info"));
});

test("protected order endpoint rejects missing authentication", async (t) => {
  const { server, baseUrl } = await startTestServer();
  t.after(() => server.close());

  const response = await fetch(`${baseUrl}/api/v1/orders`, {
    method: "POST",
    headers: { "content-type": "application/json" },
    body: JSON.stringify({}),
  });
  assert.equal(response.status, 401);
  const body = await response.json();
  assert.equal(body.success, false);
  assert.equal(body.data, null);
});

test("unknown endpoint returns the standard error shape", async (t) => {
  const { server, baseUrl } = await startTestServer();
  t.after(() => server.close());

  const response = await fetch(`${baseUrl}/api/v1/does-not-exist`);
  assert.equal(response.status, 404);
  const body = await response.json();
  assert.equal(body.success, false);
  assert.equal(body.data, null);
});

test("invalid service query returns a validation error", async (t) => {
  const { server, baseUrl } = await startTestServer();
  t.after(() => server.close());

  const response = await fetch(`${baseUrl}/api/v1/services?limit=0`);
  assert.equal(response.status, 400);
  const body = await response.json();
  assert.equal(body.success, false);
  assert.equal(body.data, null);
});
