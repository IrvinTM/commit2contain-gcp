import { createServer } from "node:http";
import { pathToFileURL } from "node:url";

const routes = {
  // Cloud Run env variables
  "/": () => ({
    service: process.env.K_SERVICE ?? "local",
    revision: process.env.K_REVISION ?? "local",
    status: "ok",
  }),
  
  "/health": () => ({ status: "ok" }),
};

function send(res, status, body) {
  res.writeHead(status, {
    "Content-Type": "application/json",
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff",
  });
  res.end(JSON.stringify(body));
}

export const server = createServer((req, res) => {
  const path = req.url.split("?")[0];
  if (!Object.hasOwn(routes, path)) return send(res, 404, { error: "not found" });
  if (req.method !== "GET") return send(res, 405, { error: "method not allowed" });
  send(res, 200, routes[path]());
});

// Start only when run directly, so the tests can import the server.
if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  const port = process.env.PORT ?? 8080;
  server.listen(port, "0.0.0.0", () => console.log(`Listening on port ${port}`));
  // Cloud Run sends SIGTERM before it stops an instance
  process.on("SIGTERM", () => server.close(() => process.exit(0)));
}

//testing another commit