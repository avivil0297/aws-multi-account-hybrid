// 16-BIT PLAYGROUND - API tier (multi-system: NES, SNES, GB/GBC, GBA, DS, N64, PS1, PSP).
// Runs on the ASG instances behind nginx (127.0.0.1 only).
//   RDS MySQL primary  : players, plays, save metadata (writes)
//   RDS read replica   : leaderboard (reads)
//   EFS (access point) : save-state files, shared by every instance in both AZs

"use strict";

const http = require("http");
const crypto = require("crypto");
const fs = require("fs");
const fsp = require("fs/promises");
const path = require("path");
const os = require("os");

const PORT = Number(process.env.PORT || 3000);
const HOST = process.env.BIND_HOST || "127.0.0.1";
const SAVE_DIR = process.env.SAVE_DIR || "/mnt/efs/retro/saves";
const MAX_SAVE_BYTES = 32 * 1024 * 1024; // N64 / PS1 / PSP states are much bigger than SNES ones (the browser gzips them: a 40 MB PSP state arrives as ~8 MB)
// Systems the site can run (EmulatorJS system names). Anything else is rejected.
const SYSTEMS = new Set(["nes", "snes", "gb", "gba", "nds", "n64", "psx", "psp"]);
const MAX_JSON_BYTES = 16 * 1024;
const LEADERBOARD_TTL_MS = 30 * 1000;

const HEX64 = /^[a-f0-9]{64}$/;
const TOKEN_RE = /^[A-Za-z0-9_-]{43}$/;
const NICK_RE = /^[\p{L}\p{N} _.\-]{2,20}$/u;

function createServer(db) {
  let lbCache = null;
  let lbCacheAt = 0;

  const httpError = (status, msg) => Object.assign(new Error(msg || "error"), { status });
  const sha256 = (s) => crypto.createHash("sha256").update(s).digest("hex");

  function send(res, status, body, headers) {
    const data = body === undefined ? "" : JSON.stringify(body);
    res.writeHead(status, {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      ...(headers || {}),
    });
    res.end(data);
  }

  function readBody(req, limit) {
    return new Promise((resolve, reject) => {
      const declared = Number(req.headers["content-length"] || 0);
      if (declared > limit) return reject(httpError(413, "payload too large"));
      const chunks = [];
      let size = 0;
      req.on("data", (c) => {
        size += c.length;
        if (size > limit) {
          reject(httpError(413, "payload too large"));
          req.destroy();
        } else {
          chunks.push(c);
        }
      });
      req.on("end", () => resolve(Buffer.concat(chunks)));
      req.on("error", reject);
    });
  }

  async function readJson(req) {
    const buf = await readBody(req, MAX_JSON_BYTES);
    try {
      return JSON.parse(buf.toString("utf8") || "{}");
    } catch {
      throw httpError(400, "invalid json");
    }
  }

  // Player identity: random bearer token issued once, stored hashed.
  // Looked up on the primary so a just-registered player is found despite replica lag.
  async function auth(req) {
    const t = req.headers["x-player-token"];
    if (typeof t !== "string" || !TOKEN_RE.test(t)) throw httpError(401, "missing token");
    const rows = await db.primary("SELECT id, nickname FROM players WHERE token_hash = ?", [sha256(t)]);
    if (!rows.length) throw httpError(401, "unknown player");
    return rows[0];
  }

  const cleanTitle = (t) =>
    String(t || "").replace(/[\u0000-\u001f<>]/g, "").trim().slice(0, 80) || "Unknown";

  const cleanSystem = (s) => (SYSTEMS.has(String(s)) ? String(s) : null);

  // First real sighting wins. A save upload does not know the title or the system, so it may
  // create the row with placeholders; the first play then fills them in.
  // (Column "platform", not "system": SYSTEM is a reserved word in MySQL 8.0.)
  async function ensureGame(hash, title, system) {
    await db.primary(
      `INSERT INTO games (rom_sha256, title, platform) VALUES (?, ?, ?)
       ON DUPLICATE KEY UPDATE
         title    = IF(title = 'Unknown', VALUES(title), title),
         platform = IF(platform = 'unknown', VALUES(platform), platform)`,
      [hash, cleanTitle(title), system || "unknown"]
    );
  }

  const savePath = (playerId, hash) => path.join(SAVE_DIR, String(playerId), hash + ".state");

  // ---------- handlers ----------

  const routes = [
    ["GET", /^\/api\/health$/, async (req, res) => {
      await db.primary("SELECT 1");
      await fsp.mkdir(SAVE_DIR, { recursive: true });
      await fsp.access(SAVE_DIR, fs.constants.W_OK);
      send(res, 200, { ok: true, db: "up", efs: "up", instance: os.hostname() });
    }],

    // Localization by country: CloudFront adds CloudFront-Viewer-Country
    ["GET", /^\/api\/config$/, async (req, res) => {
      const country = String(req.headers["cloudfront-viewer-country"] || "").toUpperCase() || null;
      send(res, 200, { country, lang: country === "IL" ? "he" : "en" });
    }],

    ["POST", /^\/api\/players$/, async (req, res) => {
      const body = await readJson(req);
      const nickname = String(body.nickname || "").trim();
      if (!NICK_RE.test(nickname)) throw httpError(400, "nickname must be 2-20 letters/digits");
      const token = crypto.randomBytes(32).toString("base64url");
      const r = await db.primary("INSERT INTO players (nickname, token_hash) VALUES (?, ?)", [nickname, sha256(token)]);
      send(res, 201, { id: r.insertId, nickname, token });
    }],

    ["GET", /^\/api\/me$/, async (req, res) => {
      const p = await auth(req);
      send(res, 200, p);
    }],

    ["POST", /^\/api\/plays$/, async (req, res) => {
      const p = await auth(req);
      const body = await readJson(req);
      const hash = String(body.romHash || "");
      if (!HEX64.test(hash)) throw httpError(400, "bad romHash");
      const system = cleanSystem(body.system);
      if (!system) throw httpError(400, "bad system");
      await ensureGame(hash, body.title, system);
      const r = await db.primary("INSERT INTO plays (player_id, rom_sha256) VALUES (?, ?)", [p.id, hash]);
      lbCache = null;
      send(res, 201, { playId: r.insertId });
    }],

    // Heartbeat: client reports elapsed seconds; capped by wall-clock time since start
    ["POST", /^\/api\/plays\/(\d+)\/heartbeat$/, async (req, res, m) => {
      const p = await auth(req);
      const body = await readJson(req);
      const secs = Math.max(0, Math.min(Number(body.seconds) || 0, 24 * 3600));
      await db.primary(
        `UPDATE plays
            SET seconds = GREATEST(seconds, LEAST(?, TIMESTAMPDIFF(SECOND, started_at, NOW()) + 5))
          WHERE id = ? AND player_id = ?`,
        [Math.floor(secs), Number(m[1]), p.id]
      );
      send(res, 204);
    }],

    // Read-heavy query -> read replica
    ["GET", /^\/api\/leaderboard$/, async (req, res) => {
      const now = Date.now();
      if (!lbCache || now - lbCacheAt > LEADERBOARD_TTL_MS) {
        const players = await db.replica(
          `SELECT p.nickname, SUM(pl.seconds) AS seconds, COUNT(*) AS sessions
             FROM plays pl JOIN players p ON p.id = pl.player_id
            GROUP BY p.id, p.nickname
            ORDER BY seconds DESC LIMIT 10`
        );
        const games = await db.replica(
          `SELECT g.title, g.platform, COUNT(DISTINCT pl.player_id) AS players, SUM(pl.seconds) AS seconds
             FROM plays pl JOIN games g ON g.rom_sha256 = pl.rom_sha256
            GROUP BY g.rom_sha256, g.title, g.platform
            ORDER BY seconds DESC LIMIT 10`
        );
        lbCache = { players, games, generatedAt: new Date(now).toISOString() };
        lbCacheAt = now;
      }
      send(res, 200, lbCache);
    }],

    ["GET", /^\/api\/saves\/([a-f0-9]{64})\/meta$/, async (req, res, m) => {
      const p = await auth(req);
      const rows = await db.primary(
        "SELECT bytes, updated_at AS updatedAt FROM saves WHERE player_id = ? AND rom_sha256 = ?",
        [p.id, m[1]]
      );
      if (!rows.length) throw httpError(404, "no save");
      send(res, 200, rows[0]);
    }],

    ["GET", /^\/api\/saves\/([a-f0-9]{64})$/, async (req, res, m) => {
      const p = await auth(req);
      const file = savePath(p.id, m[1]);
      let st;
      try {
        st = await fsp.stat(file);
      } catch {
        throw httpError(404, "no save");
      }
      res.writeHead(200, {
        "Content-Type": "application/octet-stream",
        "Content-Length": st.size,
        "Cache-Control": "no-store",
      });
      fs.createReadStream(file).pipe(res);
    }],

    // Save state -> EFS file (atomic write) + metadata row on the primary
    ["PUT", /^\/api\/saves\/([a-f0-9]{64})$/, async (req, res, m) => {
      const p = await auth(req);
      const data = await readBody(req, MAX_SAVE_BYTES);
      if (!data.length) throw httpError(400, "empty save");
      await ensureGame(m[1], "Unknown", null);
      const file = savePath(p.id, m[1]);
      await fsp.mkdir(path.dirname(file), { recursive: true });
      const tmp = file + "." + crypto.randomBytes(6).toString("hex") + ".tmp";
      await fsp.writeFile(tmp, data);
      await fsp.rename(tmp, file);
      await db.primary(
        `INSERT INTO saves (player_id, rom_sha256, bytes) VALUES (?, ?, ?)
         ON DUPLICATE KEY UPDATE bytes = VALUES(bytes), updated_at = CURRENT_TIMESTAMP`,
        [p.id, m[1], data.length]
      );
      send(res, 200, { ok: true, bytes: data.length });
    }],
  ];

  return http.createServer(async (req, res) => {
    const url = new URL(req.url, "http://local");
    try {
      for (const [method, re, handler] of routes) {
        const m = url.pathname.match(re);
        if (m && req.method === method) return await handler(req, res, m);
      }
      throw httpError(404, "not found");
    } catch (e) {
      const status = e.status || 500;
      if (status >= 500) console.error(req.method, url.pathname, e);
      if (!res.headersSent) send(res, status, { error: status >= 500 ? "internal error" : e.message });
      else res.destroy();
    }
  });
}

module.exports = { createServer };

if (require.main === module) {
  const db = require("./db");
  const server = createServer(db);
  server.listen(PORT, HOST, () => console.log(`retro-api listening on ${HOST}:${PORT}`));

  // Create tables in the background; keep retrying until the DB is reachable.
  (async function migrateLoop(attempt = 1) {
    try {
      await db.migrate();
      console.log("schema ready");
    } catch (e) {
      console.error(`migration attempt ${attempt} failed: ${e.code || e.message}`);
      setTimeout(() => migrateLoop(attempt + 1), Math.min(30000, attempt * 3000));
    }
  })();

  const shutdown = () => {
    server.close(() => {
      db.close();
      process.exit(0);
    });
    setTimeout(() => process.exit(0), 5000).unref();
  };
  process.on("SIGTERM", shutdown);
  process.on("SIGINT", shutdown);
}
