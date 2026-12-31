// Data tier access: RDS MySQL primary (writes) + read replica (reads).
// Credentials come only from AWS Secrets Manager - nothing is hardcoded.
// When Secrets Manager rotates the password, the next query fails with an auth
// error; we then re-read the secret, rebuild the pools and retry once.

"use strict";

const fs = require("fs");
const path = require("path");
const mysql = require("mysql2/promise");
const { getSecretValue } = require("./aws");

const REGION = process.env.AWS_REGION || "us-east-1";
const SECRET_ID = process.env.DB_SECRET_ID;          // ARN of the RDS secret (auto-rotated)
const WRITER_HOST = process.env.DB_WRITER_HOST;      // RDS primary endpoint (FQDN)
const READER_HOST = process.env.DB_READER_HOST;      // read replica endpoint (FQDN)
const DB_PORT = Number(process.env.DB_PORT || 3306);
const DB_NAME = process.env.DB_NAME || "retro";
const CA_PATH = process.env.RDS_CA_BUNDLE || path.join(__dirname, "certs", "global-bundle.pem");

if (!/^[a-z0-9_]{1,32}$/.test(DB_NAME)) throw new Error("Invalid DB_NAME");

const AUTH_ERRORS = new Set(["ER_ACCESS_DENIED_ERROR", "ER_DBACCESS_DENIED_ERROR"]);

// SECRETS_ENDPOINT is only set in the local Docker simulation (mock Secrets Manager).
const SECRETS_ENDPOINT = process.env.SECRETS_ENDPOINT || undefined;
let pools = null;
let loading = null;
let caCache = null;

function ca() {
  if (!caCache) caCache = fs.readFileSync(CA_PATH);
  return caCache;
}

async function loadSecret() {
  if (!SECRET_ID) throw new Error("DB_SECRET_ID is not set");
  const out = await getSecretValue(SECRET_ID, { region: REGION, endpoint: SECRETS_ENDPOINT });
  const s = JSON.parse(out.SecretString);
  if (!s.username || !s.password) throw new Error("Secret is missing username/password");
  return s;
}

function connOptions(host, s, database) {
  return {
    host,
    port: Number(s.port || DB_PORT),
    user: s.username,
    password: s.password,
    database,
    // Encryption in transit: TLS to RDS, certificate verified against the RDS CA bundle
    ssl: { ca: ca(), rejectUnauthorized: true },
    connectTimeout: 5000,
    charset: "utf8mb4",
  };
}

async function init() {
  const s = await loadSecret();
  const writerHost = WRITER_HOST || s.host;
  if (!writerHost) throw new Error("DB_WRITER_HOST is not set and the secret has no host");

  // Make sure the schema exists (runs against the primary only)
  const boot = await mysql.createConnection(connOptions(writerHost, s, undefined));
  try {
    await boot.query("CREATE DATABASE IF NOT EXISTS `" + DB_NAME + "` CHARACTER SET utf8mb4");
  } finally {
    await boot.end();
  }

  const mk = (host) =>
    mysql.createPool({ ...connOptions(host, s, DB_NAME), waitForConnections: true, connectionLimit: 10 });

  const writer = mk(writerHost);
  const reader = READER_HOST ? mk(READER_HOST) : writer;
  return { writer, reader };
}

function getPools() {
  if (pools) return Promise.resolve(pools);
  if (!loading) {
    loading = init()
      .then((p) => { pools = p; loading = null; return p; })
      .catch((e) => { loading = null; throw e; });
  }
  return loading;
}

function reset() {
  const old = pools;
  pools = null;
  if (old) {
    old.writer.end().catch(() => {});
    if (old.reader !== old.writer) old.reader.end().catch(() => {});
  }
}

const CONN_ERRORS = new Set(["PROTOCOL_CONNECTION_LOST", "ECONNRESET", "EPIPE", "ER_CON_COUNT_ERROR"]);

// One retry for a dropped pooled connection, one for a rotated password.
async function run(kind, method, sql, params) {
  let authRetried = false;
  let connRetried = false;
  for (;;) {
    const p = await getPools();
    try {
      const [rows] = await p[kind][method](sql, params);
      return rows;
    } catch (e) {
      if (!authRetried && AUTH_ERRORS.has(e.code)) {
        console.warn("DB auth failed - secret probably rotated, reloading credentials");
        authRetried = true;
        reset();
        continue;
      }
      if (!connRetried && CONN_ERRORS.has(e.code)) {
        connRetried = true;
        continue;
      }
      throw e;
    }
  }
}

const SCHEMA = [
  `CREATE TABLE IF NOT EXISTS players (
     id INT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
     nickname VARCHAR(20) NOT NULL,
     token_hash CHAR(64) NOT NULL UNIQUE,
     created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
   ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`,
  `CREATE TABLE IF NOT EXISTS games (
     rom_sha256 CHAR(64) PRIMARY KEY,
     title VARCHAR(80) NOT NULL,
     platform VARCHAR(8) NOT NULL DEFAULT 'unknown',
     first_seen TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
   ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`,
  `CREATE TABLE IF NOT EXISTS plays (
     id BIGINT UNSIGNED AUTO_INCREMENT PRIMARY KEY,
     player_id INT UNSIGNED NOT NULL,
     rom_sha256 CHAR(64) NOT NULL,
     started_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
     seconds INT UNSIGNED NOT NULL DEFAULT 0,
     INDEX idx_player (player_id),
     INDEX idx_game (rom_sha256),
     CONSTRAINT fk_plays_player FOREIGN KEY (player_id) REFERENCES players(id),
     CONSTRAINT fk_plays_game FOREIGN KEY (rom_sha256) REFERENCES games(rom_sha256)
   ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`,
  `CREATE TABLE IF NOT EXISTS saves (
     player_id INT UNSIGNED NOT NULL,
     rom_sha256 CHAR(64) NOT NULL,
     bytes INT UNSIGNED NOT NULL,
     updated_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP,
     PRIMARY KEY (player_id, rom_sha256),
     CONSTRAINT fk_saves_player FOREIGN KEY (player_id) REFERENCES players(id),
     CONSTRAINT fk_saves_game FOREIGN KEY (rom_sha256) REFERENCES games(rom_sha256)
   ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4`,
];

async function migrate() {
  for (const stmt of SCHEMA) await run("writer", "query", stmt);
  // v2 (multi-system): databases created by v1 have no games.platform column.
  // MySQL 8.0 has no "ADD COLUMN IF NOT EXISTS", so look it up first.
  const col = await run(
    "writer", "execute",
    "SELECT 1 FROM information_schema.columns WHERE table_schema = ? AND table_name = 'games' AND column_name = 'platform'",
    [DB_NAME]
  );
  if (!col.length) {
    await run("writer", "query", "ALTER TABLE games ADD COLUMN platform VARCHAR(8) NOT NULL DEFAULT 'unknown' AFTER title");
  }
}

module.exports = {
  // writes and read-after-write lookups -> primary
  primary: (sql, params) => run("writer", "execute", sql, params),
  // heavy read-only queries -> read replica (offloads the primary)
  replica: (sql, params) => run("reader", "execute", sql, params),
  migrate,
  close: reset,
};
