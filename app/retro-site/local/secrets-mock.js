// Minimal stand-in for AWS Secrets Manager GetSecretValue (local testing only).
// Reads the CURRENT credentials from /secrets/db.json on every call, so ./rotate.sh can change
// them while the app runs, exactly like an RDS-managed rotation does in AWS.
"use strict";
const http = require("http");
const fs = require("fs");

http.createServer((req, res) => {
  let body = "";
  req.on("data", (c) => { body += c; if (body.length > 4096) req.destroy(); });
  req.on("end", () => {
    const target = req.headers["x-amz-target"] || "";
    if (req.method !== "POST" || target !== "secretsmanager.GetSecretValue") {
      res.writeHead(400, { "Content-Type": "application/x-amz-json-1.1" });
      return res.end(JSON.stringify({ __type: "InvalidRequestException" }));
    }
    let id = "";
    try { id = JSON.parse(body).SecretId; } catch (e) { /* bad json */ }
    if (id !== "local/retro-db") {
      res.writeHead(400, { "Content-Type": "application/x-amz-json-1.1" });
      return res.end(JSON.stringify({ __type: "ResourceNotFoundException" }));
    }
    const secret = fs.readFileSync("/secrets/db.json", "utf8");
    res.writeHead(200, { "Content-Type": "application/x-amz-json-1.1" });
    res.end(JSON.stringify({ Name: id, SecretString: secret }));
  });
}).listen(4566, () => console.log("secrets mock on :4566"));
